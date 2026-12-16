"""Sends Firebase Cloud Messaging alerts to the phone app.

Needs a service account key from Firebase Console:
Project settings > Service accounts > Generate new private key,
saved as firebase-service-account.json in the project root.
"""

import logging
import threading
from pathlib import Path

log = logging.getLogger("rats.push")

ROOT = Path(__file__).resolve().parent.parent
CREDENTIALS = ROOT / "firebase-service-account.json"
TOPIC = "rat-alerts"
CHANNEL_ID = "rat_alerts"


class Push:
    def __init__(self):
        self._app = None
        self._tried = False
        self._lock = threading.Lock()
        self.error = None
        self.sent = 0

    def status(self):
        if not CREDENTIALS.exists():
            return {"ready": False, "error": "ملف firebase-service-account.json غير موجود على اللابتوب", "sent": self.sent}
        return {"ready": self.error is None, "error": self.error, "sent": self.sent}

    def send_alert(self, event):
        threading.Thread(target=self._send, args=(event,), name="push", daemon=True).start()

    def _ensure_app(self):
        with self._lock:
            if self._tried:
                return self._app
            self._tried = True
            if not CREDENTIALS.exists():
                self.error = "ملف firebase-service-account.json غير موجود على اللابتوب"
                log.warning("Push disabled: %s is missing", CREDENTIALS.name)
                return None
            try:
                import firebase_admin
                from firebase_admin import credentials

                self._app = firebase_admin.initialize_app(credentials.Certificate(str(CREDENTIALS)))
                self.error = None
            except Exception:
                log.exception("Firebase init failed")
                self.error = "تعذّر تهيئة Firebase. تأكد من ملف حساب الخدمة."
            return self._app

    def _send(self, event):
        if self._ensure_app() is None:
            return
        from firebase_admin import messaging

        percent = round(event["confidence"] * 100)
        body = f"{event['cameraName']} · ثقة {percent}%"
        if event.get("repelled"):
            body += " · تم تشغيل الطرد"
        message = messaging.Message(
            topic=TOPIC,
            notification=messaging.Notification(title="تم رصد جرذ!", body=body),
            android=messaging.AndroidConfig(
                priority="high",
                notification=messaging.AndroidNotification(channel_id=CHANNEL_ID, sound="default"),
            ),
            data={"camera": event["camera"], "time": event["time"], "snapshot": event["snapshot"]},
        )
        try:
            messaging.send(message)
            self.sent += 1
            self.error = None
        except Exception:
            log.exception("Push send failed")
            self.error = "فشل إرسال الإشعار الأخير. تأكد من اتصال اللابتوب بالإنترنت."


push = Push()


if __name__ == "__main__":
    # Startup self-check printed by run.bat: verifies the key with a dry-run send.
    if not CREDENTIALS.exists():
        print("[الإشعارات] ✗ ملف firebase-service-account.json غير موجود في:", ROOT)
    else:
        try:
            import firebase_admin
            from firebase_admin import credentials, messaging

            firebase_admin.initialize_app(credentials.Certificate(str(CREDENTIALS)))
            messaging.send(messaging.Message(topic=TOPIC, data={"check": "1"}), dry_run=True)
            print("[الإشعارات] ✓ جاهزة")
        except ImportError:
            print("[الإشعارات] ✗ مكتبة firebase-admin غير مثبتة")
        except Exception as exc:
            print("[الإشعارات] ✗ فشل الاتصال بـ Firebase:", exc)
            print("  تأكد من الإنترنت ومن صحة ساعة وتاريخ الجهاز.")
