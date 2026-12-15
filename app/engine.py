import logging
import threading
import time
from datetime import datetime
from pathlib import Path

import cv2

from app.cameras import CAMERA_NAMES, registry
from app.detector import MODEL_NAME, detector
from app.hub import hub
from app.push import push
from app.repeller import repellers

log = logging.getLogger("rats.engine")

ROOT = Path(__file__).resolve().parent.parent
SNAPSHOTS = ROOT / "data" / "snapshots"
ALERT_COOLDOWN = 12
CONFIRM_FRAMES = 2
_stop = threading.Event()


def start():
    SNAPSHOTS.mkdir(parents=True, exist_ok=True)
    threading.Thread(target=detector.load, name="model-loader", daemon=True).start()
    threading.Thread(target=_infer_loop, name="inference", daemon=True).start()
    threading.Thread(target=_compose_loop, name="composer", daemon=True).start()
    repellers.start()


def shutdown():
    _stop.set()
    repellers.shutdown()
    for camera_id in list(registry.cameras):
        registry.stop(camera_id)


def _infer_loop():
    while not _stop.is_set():
        active = [camera for camera in registry.cameras.values() if camera.running]
        if not active or not detector.ready:
            time.sleep(0.3)
            continue
        worked = False
        for camera in active:
            if _stop.is_set() or not camera.running:
                continue
            grabbed = registry.copy_raw(camera)
            if grabbed is None:
                continue
            frame, _seq = grabbed
            worked = True
            started = time.perf_counter()
            try:
                detections = detector.detect(frame)
            except Exception:
                log.exception("Detection failed on %s", camera.camera_id)
                continue
            registry.set_detections(camera, detections)
            registry.note_detection_tick(camera)
            if detections:
                camera.hit_streak += 1
            else:
                camera.hit_streak = 0
            now = time.time()
            if camera.hit_streak >= CONFIRM_FRAMES and now - camera.last_alert_at >= ALERT_COOLDOWN:
                camera.last_alert_at = now
                try:
                    _alert(camera, frame, detections)
                except Exception:
                    log.exception("Alert failed on %s", camera.camera_id)
            remaining = 0.08 - (time.perf_counter() - started)
            if remaining > 0:
                time.sleep(remaining)
        if not worked:
            time.sleep(0.05)


def _compose_loop():
    seen = {}
    while not _stop.is_set():
        wrote = False
        for camera in registry.cameras.values():
            if not camera.running:
                seen.pop(camera.camera_id, None)
                continue
            grabbed = registry.copy_raw(camera)
            if grabbed is None:
                continue
            frame, seq = grabbed
            stamp = (seq, camera.detections_at)
            if seen.get(camera.camera_id) == stamp:
                continue
            seen[camera.camera_id] = stamp
            detections = registry.get_detections(camera)
            if detections:
                frame = detector.draw(frame, detections)
            frame = _fit(frame, 1280)
            ok, encoded = cv2.imencode(".jpg", frame, [int(cv2.IMWRITE_JPEG_QUALITY), 72])
            if ok:
                registry.set_jpeg(camera, encoded.tobytes())
                wrote = True
        time.sleep(0.03 if wrote else 0.08)


def _alert(camera, frame, detections):
    best = detections[0]
    stamped = detector.draw(frame, detections)
    filename = f"{camera.camera_id}_{datetime.now().strftime('%Y%m%d_%H%M%S')}.jpg"
    path = SNAPSHOTS / filename
    cv2.imwrite(str(path), stamped)
    _trim_snapshots()
    event = {
        "camera": camera.camera_id,
        "cameraName": CAMERA_NAMES[camera.camera_id],
        "label": best["label"],
        "confidence": round(best["confidence"], 2),
        "time": datetime.now().isoformat(timespec="seconds"),
        "snapshot": f"/snapshots/{filename}",
        "repelled": repellers.trigger_for_alert(camera.camera_id),
    }
    hub.publish(event)
    push.send_alert(event)
    log.info("Rodent alert on %s at %.0f%%", camera.camera_id, best["confidence"] * 100)


def _fit(frame, max_width):
    height, width = frame.shape[:2]
    if width <= max_width:
        return frame
    scale = max_width / width
    return cv2.resize(frame, (max_width, int(height * scale)), interpolation=cv2.INTER_AREA)


def _trim_snapshots():
    files = sorted(SNAPSHOTS.glob("*.jpg"), key=lambda item: item.stat().st_mtime, reverse=True)
    for stale in files[40:]:
        stale.unlink(missing_ok=True)


def model_status():
    return {
        "ready": detector.ready,
        "name": "YOLOv8-World",
        "file": MODEL_NAME,
        "prompts": ["brown rat", "house mouse"],
        "error": detector.error,
        "confidence": detector.confidence,
    }
