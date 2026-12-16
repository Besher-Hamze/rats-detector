import asyncio
import ipaddress
import logging
import os
import re
from contextlib import asynccontextmanager
from pathlib import Path

os.environ.setdefault(
    "OPENCV_FFMPEG_CAPTURE_OPTIONS",
    "rtsp_transport;tcp|fflags;nobuffer|flags;low_delay|max_delay;500000",
)
logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
logging.getLogger("ultralytics").setLevel(logging.ERROR)

from fastapi import FastAPI, HTTPException, Query, Request
from fastapi.responses import FileResponse, StreamingResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field

from app.cameras import registry
from app.detector import detector
from app.engine import SNAPSHOTS, model_status, shutdown, start
from app.hub import hub
from app.push import push
from app.repeller import DEFAULT_SECONDS, MAX_SECONDS, RepellerError, repellers

STATIC = Path(__file__).resolve().parent / "static"
SNAPSHOTS.mkdir(parents=True, exist_ok=True)
IPV4 = re.compile(r"^(?:\d{1,3}\.){3}\d{1,3}$")
USER = re.compile(r"^[A-Za-z0-9_.@-]{1,32}$")


class CameraStart(BaseModel):
    ip: str
    port: int = Field(default=554, ge=1, le=65535)
    username: str
    password: str = Field(min_length=1, max_length=64)
    stream: str = "stream2"


class SettingsUpdate(BaseModel):
    confidence: float | None = Field(default=None, ge=0.05, le=0.9)
    autoRepel: bool | None = None


class RepellerAddress(BaseModel):
    ip: str


class RepelStart(BaseModel):
    seconds: int = Field(default=DEFAULT_SECONDS, ge=1, le=MAX_SECONDS)


@asynccontextmanager
async def lifespan(_app):
    SNAPSHOTS.mkdir(parents=True, exist_ok=True)
    start()
    yield
    shutdown()


app = FastAPI(title="كاشف القوارض", lifespan=lifespan)
app.mount("/static", StaticFiles(directory=STATIC), name="static")
app.mount("/snapshots", StaticFiles(directory=SNAPSHOTS), name="snapshots")


@app.get("/")
def index():
    return FileResponse(
        STATIC / "index.html",
        headers={"Cache-Control": "no-cache, no-store, must-revalidate"},
    )


@app.get("/api/status")
def status():
    return {
        "model": model_status(),
        "cameras": registry.status(),
        "repellers": repellers.status(),
        "autoRepel": repellers.auto,
        "push": push.status(),
    }


# طلب واحد مفتوح بدل استعلام متكرر: باقة ngrok بتحسب كل طلب.
@app.get("/api/status/stream")
async def status_stream(request: Request):
    async def generate():
        while not await request.is_disconnected():
            yield f"data: {_dump(status())}\n\n"
            await asyncio.sleep(2)

    return StreamingResponse(
        generate(),
        media_type="text/event-stream",
        headers={"Cache-Control": "no-cache", "Connection": "keep-alive"},
    )


@app.post("/api/settings")
def update_settings(body: SettingsUpdate):
    if body.confidence is not None:
        detector.set_confidence(body.confidence)
    if body.autoRepel is not None:
        repellers.auto = body.autoRepel
    return {"confidence": detector.confidence, "autoRepel": repellers.auto}


@app.post("/api/repellers/{camera_id}/start")
def start_repeller(camera_id: str, body: RepelStart | None = None):
    _known_repeller(camera_id)
    seconds = body.seconds if body else DEFAULT_SECONDS
    try:
        return repellers.repel(camera_id, seconds)
    except RepellerError as error:
        raise HTTPException(status_code=502, detail=str(error)) from error


@app.post("/api/repellers/{camera_id}/ip")
def set_repeller_ip(camera_id: str, body: RepellerAddress):
    _known_repeller(camera_id)
    ip = body.ip.strip()
    if not _valid_ip(ip) or not _local_ip(ip):
        raise HTTPException(status_code=400, detail="اكتب عنوان IP محلي صحيح، مثل 192.168.1.30")
    repellers.set_ip(camera_id, ip)
    return repellers.status()[camera_id]


@app.post("/api/repellers/{camera_id}/stop")
def stop_repeller(camera_id: str):
    _known_repeller(camera_id)
    try:
        return repellers.stop(camera_id)
    except RepellerError as error:
        raise HTTPException(status_code=502, detail=str(error)) from error


@app.post("/api/cameras/{camera_id}/start")
def start_camera(camera_id: str, body: CameraStart):
    _known_camera(camera_id)
    ip = body.ip.strip()
    if not _valid_ip(ip):
        raise HTTPException(status_code=400, detail="اكتب عنوان IP صحيح، مثل 192.168.1.25")
    username = body.username.strip()
    if not USER.match(username):
        raise HTTPException(status_code=400, detail="اسم المستخدم فيه رموز غير مدعومة")
    if body.stream not in {"stream1", "stream2"}:
        raise HTTPException(status_code=400, detail="اختر جودة البث من القائمة")
    registry.start(camera_id, ip, body.port, username, body.password, body.stream)
    return {"ok": True, "camera": camera_id, "status": "connecting"}


@app.post("/api/cameras/{camera_id}/stop")
def stop_camera(camera_id: str):
    _known_camera(camera_id)
    registry.stop(camera_id)
    return {"ok": True, "camera": camera_id, "status": "idle"}


@app.get("/api/cameras/{camera_id}/stream")
async def stream_camera(camera_id: str, request: Request, fps: float = Query(default=14, ge=1, le=14)):
    _known_camera(camera_id)
    camera = registry.get(camera_id)

    async def frames():
        last = None
        while True:
            if await request.is_disconnected():
                break
            if not camera.running:
                break
            payload = registry.get_jpeg(camera)
            if payload and payload is not last:
                last = payload
                yield b"--frame\r\nContent-Type: image/jpeg\r\n\r\n" + payload + b"\r\n"
            await asyncio.sleep(1 / fps)

    return StreamingResponse(
        frames(),
        media_type="multipart/x-mixed-replace; boundary=frame",
        headers={"Cache-Control": "no-cache, no-store, must-revalidate", "Pragma": "no-cache"},
    )


@app.get("/api/events/recent")
def recent_events():
    return hub.snapshot()


@app.get("/api/events")
async def events(request: Request):
    queue = asyncio.Queue(maxsize=20)
    loop = asyncio.get_running_loop()
    hub.subscribe(loop, queue)

    async def generate():
        try:
            while True:
                if await request.is_disconnected():
                    break
                try:
                    event = await asyncio.wait_for(queue.get(), timeout=15)
                except asyncio.TimeoutError:
                    yield ": ping\n\n"
                    continue
                yield f"data: {_dump(event)}\n\n"
        finally:
            hub.unsubscribe(queue)

    return StreamingResponse(
        generate(),
        media_type="text/event-stream",
        headers={"Cache-Control": "no-cache", "Connection": "keep-alive"},
    )


def _known_camera(camera_id):
    if camera_id not in registry.cameras:
        raise HTTPException(status_code=404, detail="الكاميرا غير معروفة")


def _known_repeller(camera_id):
    if camera_id not in repellers.status():
        raise HTTPException(status_code=404, detail="لا توجد وحدة طرد لهذه الكاميرا")


def _valid_ip(ip):
    if not IPV4.match(ip):
        return False
    return all(0 <= int(part) <= 255 for part in ip.split("."))


def _local_ip(ip):
    try:
        address = ipaddress.IPv4Address(ip)
    except ValueError:
        return False
    return address.is_private and not address.is_loopback and not address.is_unspecified


def _dump(event):
    import json

    return json.dumps(event, ensure_ascii=False)
