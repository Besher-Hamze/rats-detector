import logging
import threading
import time
from dataclasses import dataclass, field
from urllib.parse import quote

import cv2

try:
    cv2.utils.logging.setLogLevel(cv2.utils.logging.LOG_LEVEL_ERROR)
except Exception:
    pass

log = logging.getLogger("rats.cameras")

CAMERA_NAMES = {
    "cam1": "الكاميرا الأولى",
    "cam2": "الكاميرا الثانية",
}


@dataclass
class CameraState:
    camera_id: str
    running: bool = False
    status: str = "idle"
    message: str = ""
    fps: float = 0.0
    detect_fps: float = 0.0
    raw: object = None
    jpeg: bytes | None = None
    detections: list = field(default_factory=list)
    detections_at: float = 0.0
    hit_streak: int = 0
    last_alert_at: float = 0.0
    frame_count: int = 0
    detect_count: int = 0
    seq: int = 0
    window_started: float = field(default_factory=time.time)
    detect_window_started: float = field(default_factory=time.time)
    token: int = 0
    cap: object = None
    thread: threading.Thread | None = None
    lock: threading.Lock = field(default_factory=threading.Lock)
    url: str = ""


class CameraRegistry:
    def __init__(self):
        self.cameras = {key: CameraState(key) for key in CAMERA_NAMES}

    def get(self, camera_id):
        camera = self.cameras.get(camera_id)
        if camera is None:
            raise KeyError(camera_id)
        return camera

    def start(self, camera_id, ip, port, username, password, stream):
        camera = self.get(camera_id)
        self.stop(camera_id)
        user = quote(username, safe="")
        secret = quote(password, safe="")
        token = camera.token + 1
        camera.token = token
        camera.url = f"rtsp://{user}:{secret}@{ip}:{port}/{stream}"
        camera.running = True
        camera.status = "connecting"
        camera.message = "عم يحاول يتصل بالكاميرا"
        camera.fps = 0.0
        camera.detect_fps = 0.0
        camera.detections = []
        camera.hit_streak = 0
        camera.frame_count = 0
        camera.detect_count = 0
        camera.window_started = time.time()
        camera.detect_window_started = time.time()
        with camera.lock:
            camera.raw = None
            camera.jpeg = None
        camera.thread = threading.Thread(
            target=self._read_loop,
            args=(camera, token),
            name=f"reader-{camera_id}",
            daemon=True,
        )
        camera.thread.start()

    def stop(self, camera_id):
        camera = self.get(camera_id)
        camera.running = False
        camera.token += 1
        cap = camera.cap
        camera.cap = None
        if cap is not None:
            cap.release()
        thread = camera.thread
        if thread is not None and thread is not threading.current_thread():
            thread.join(timeout=2)
        camera.thread = None
        camera.status = "idle"
        camera.message = ""
        camera.fps = 0.0
        camera.detections = []
        camera.hit_streak = 0
        with camera.lock:
            camera.raw = None
            camera.jpeg = None
        camera.url = ""

    def copy_raw(self, camera):
        with camera.lock:
            if camera.raw is None:
                return None
            return camera.raw.copy(), camera.seq

    def set_jpeg(self, camera, payload):
        with camera.lock:
            camera.jpeg = payload

    def get_jpeg(self, camera):
        with camera.lock:
            return camera.jpeg

    def set_detections(self, camera, detections):
        with camera.lock:
            camera.detections = detections
            camera.detections_at = time.time()

    def get_detections(self, camera):
        with camera.lock:
            if camera.detections and time.time() - camera.detections_at > 3:
                return []
            return list(camera.detections)

    def note_detection_tick(self, camera):
        camera.detect_count += 1
        elapsed = time.time() - camera.detect_window_started
        if elapsed >= 1:
            camera.detect_fps = round(camera.detect_count / elapsed, 1)
            camera.detect_count = 0
            camera.detect_window_started = time.time()

    def status(self):
        payload = {}
        for camera_id, camera in self.cameras.items():
            detections = self.get_detections(camera)
            payload[camera_id] = {
                "name": CAMERA_NAMES[camera_id],
                "status": camera.status,
                "message": camera.message,
                "fps": camera.fps,
                "detectFps": camera.detect_fps,
                "active": [
                    {"label": item["label"], "confidence": round(item["confidence"], 2)}
                    for item in detections
                ],
            }
        return payload

    def _read_loop(self, camera, token):
        while camera.running and camera.token == token:
            cap = cv2.VideoCapture(camera.url, cv2.CAP_FFMPEG)
            cap.set(cv2.CAP_PROP_BUFFERSIZE, 1)
            if camera.token != token:
                cap.release()
                break
            camera.cap = cap
            if not cap.isOpened():
                camera.status = "error"
                camera.message = "ما قدرنا نوصل للبث. تأكد من الـ IP، وحساب الكاميرا، وإنو الجهازين على نفس الشبكة."
                cap.release()
                if camera.cap is cap:
                    camera.cap = None
                self._wait(camera, token, 3)
                continue

            camera.status = "live"
            camera.message = "البث شغال"
            failures = 0
            while camera.running and camera.token == token:
                ok, frame = cap.read()
                if not ok or frame is None:
                    failures += 1
                    if failures > 40:
                        break
                    time.sleep(0.05)
                    continue
                failures = 0
                with camera.lock:
                    camera.raw = frame
                    camera.seq += 1
                camera.frame_count += 1
                elapsed = time.time() - camera.window_started
                if elapsed >= 1:
                    camera.fps = round(camera.frame_count / elapsed, 1)
                    camera.frame_count = 0
                    camera.window_started = time.time()
            cap.release()
            if camera.cap is cap:
                camera.cap = None
            if camera.running and camera.token == token:
                camera.status = "reconnecting"
                camera.message = "انقطع البث، عم نعيد الاتصال"
                self._wait(camera, token, 2)
        log.info("Reader stopped for %s", camera.camera_id)

    @staticmethod
    def _wait(camera, token, seconds):
        deadline = time.time() + seconds
        while camera.running and camera.token == token and time.time() < deadline:
            time.sleep(0.1)


registry = CameraRegistry()
