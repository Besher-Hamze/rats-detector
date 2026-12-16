"""Talks to the ESP32 ultrasonic repellers on the local network.

Each camera has an ESP32 in the same room. The laptop is the only device that
talks to them, so the phone controls them through this server.
"""

import json
import logging
import threading
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import urlopen

log = logging.getLogger("rats.repeller")

# العناوين الافتراضية لوحدة ESP32 في غرفة كل كاميرا. تُغيَّر من صفحة المتصفح،
# وتُحفظ التغييرات في SETTINGS_FILE.
DEVICES = {
    "cam1": "192.168.137.130",
    "cam2": "192.168.137.131",
}
SETTINGS_FILE = Path(__file__).resolve().parent.parent / "data" / "repellers.json"
DEFAULT_SECONDS = 10
MAX_SECONDS = 60
POLL_SECONDS = 3
TIMEOUT_SECONDS = 3


class RepellerError(Exception):
    pass


def _saved_ips():
    try:
        saved = json.loads(SETTINGS_FILE.read_text(encoding="utf-8"))
        return {key: str(saved[key]) for key in DEVICES if saved.get(key)}
    except FileNotFoundError:
        return {}
    except (OSError, ValueError, AttributeError):
        log.warning("Could not read %s; using the default addresses", SETTINGS_FILE)
        return {}


class Repellers:
    def __init__(self):
        self.auto = True
        self._lock = threading.Lock()
        self._stop = threading.Event()
        self._state = {
            camera_id: {"ip": ip, "online": False, "active": False, "remaining": 0}
            for camera_id, ip in {**DEVICES, **_saved_ips()}.items()
        }

    def start(self):
        threading.Thread(target=self._poll_loop, name="repeller-poll", daemon=True).start()

    def shutdown(self):
        self._stop.set()

    def status(self):
        with self._lock:
            return {camera_id: dict(state) for camera_id, state in self._state.items()}

    def set_ip(self, camera_id, ip):
        with self._lock:
            if self._state[camera_id]["ip"] != ip:
                self._state[camera_id] = {"ip": ip, "online": False, "active": False, "remaining": 0}
            ips = {key: state["ip"] for key, state in self._state.items()}
            SETTINGS_FILE.parent.mkdir(parents=True, exist_ok=True)
            SETTINGS_FILE.write_text(json.dumps(ips, indent=2), encoding="utf-8")

    def repel(self, camera_id, seconds=DEFAULT_SECONDS):
        seconds = max(1, min(MAX_SECONDS, int(seconds)))
        return self._call(camera_id, "/repel?" + urlencode({"seconds": seconds}))

    def stop(self, camera_id):
        return self._call(camera_id, "/stop")

    def trigger_for_alert(self, camera_id):
        """Starts the repeller in the camera's room without blocking detection."""
        if not self.auto or camera_id not in DEVICES:
            return False
        threading.Thread(target=self._repel_quietly, args=(camera_id,), daemon=True).start()
        return True

    def _repel_quietly(self, camera_id):
        try:
            self.repel(camera_id)
            log.info("Repeller started for %s", camera_id)
        except RepellerError as error:
            log.warning("Repeller for %s failed: %s", camera_id, error)

    def _call(self, camera_id, path):
        with self._lock:
            ip = self._state[camera_id]["ip"]
        try:
            with urlopen(f"http://{ip}{path}", timeout=TIMEOUT_SECONDS) as response:
                payload = json.loads(response.read().decode("utf-8"))
        except (OSError, ValueError) as error:
            self._update(camera_id, ip, None)
            raise RepellerError(
                f"تعذّر الوصول إلى وحدة ESP32 على {ip}. تأكد أنها تعمل ومتصلة بنفس الشبكة."
            ) from error
        self._update(camera_id, ip, payload)
        return self.status()[camera_id]

    def _update(self, camera_id, ip, payload):
        with self._lock:
            state = self._state[camera_id]
            if state["ip"] != ip:
                return  # the address was changed while this request was running
            if payload is None:
                state.update(online=False, active=False, remaining=0)
            else:
                state.update(
                    online=True,
                    active=bool(payload.get("active")),
                    remaining=int(payload.get("remaining_s") or 0),
                )

    def _poll_loop(self):
        while not self._stop.wait(POLL_SECONDS):
            for camera_id in DEVICES:
                try:
                    self._call(camera_id, "/status")
                except RepellerError:
                    pass


repellers = Repellers()
