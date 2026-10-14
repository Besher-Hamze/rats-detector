import logging
import threading
from pathlib import Path

import cv2
import numpy as np
from PIL import Image, ImageDraw, ImageFont

log = logging.getLogger("rats.detector")

LABELS = {
    "brown rat": "فأر",
    "house mouse": "فأر",
    "rat": "فأر",
    "mouse": "فأر",
}
MODEL_NAME = "yolov8m-worldv2.pt"
RODENTS = ["brown rat", "house mouse"]
DISTRACTORS = ["human hand", "person"]
PROMPTS = [*RODENTS, *DISTRACTORS]


def _class_name(names, cls_id):
    if isinstance(names, dict):
        value = names.get(cls_id, "")
    elif isinstance(names, (list, tuple)) and 0 <= cls_id < len(names):
        value = names[cls_id]
    else:
        value = ""
    return str(value).strip().lower()


def _shape_arabic(text):
    import arabic_reshaper
    from bidi.algorithm import get_display

    return get_display(arabic_reshaper.reshape(text))


def _load_font(size):
    candidates = [
        Path(r"C:\Windows\Fonts\tahoma.ttf"),
        Path(r"C:\Windows\Fonts\arial.ttf"),
        Path(r"C:\Windows\Fonts\segoeui.ttf"),
    ]
    for path in candidates:
        if path.exists():
            return ImageFont.truetype(str(path), size)
    return ImageFont.load_default()


class RodentDetector:
    def __init__(self):
        self.model = None
        self.ready = False
        self.error = None
        self.confidence = 0.24
        self.device = None
        self._lock = threading.Lock()
        self._fonts = {}

    def load(self):
        try:
            from ultralytics import YOLO

            log.info("Loading %s", MODEL_NAME)
            model = YOLO(MODEL_NAME)
            try:
                model.set_classes([*PROMPTS, " "])
            except Exception:
                log.exception("Background prompt was rejected; using the class list only")
                model.set_classes(PROMPTS)
            self._keep = list(range(len(RODENTS)))
            blank = np.zeros((360, 640, 3), dtype=np.uint8)
            model.predict(blank, conf=self.confidence, verbose=False, imgsz=640, classes=self._keep)
            self.model = model
            self.ready = True
            self.error = None
            names = getattr(model, "names", {})
            log.info("Model ready. Classes: %s", names)
        except Exception:
            log.exception("Model load failed")
            self.ready = False
            self.error = "تعذر تحميل نموذج الكشف. أول تشغيل بحاجة لإنترنت، بعدين بيشتغل محلياً."

    def set_confidence(self, value):
        self.confidence = min(0.9, max(0.05, float(value)))

    def detect(self, frame):
        if not self.ready or self.model is None:
            return []
        with self._lock:
            results = self.model.predict(
                frame,
                conf=self.confidence,
                verbose=False,
                imgsz=640,
                max_det=8,
                classes=self._keep,
            )
        found = []
        if not results:
            return found
        boxes = results[0].boxes
        if boxes is None or len(boxes) == 0:
            return found
        names = results[0].names
        for box in boxes:
            cls_id = int(box.cls[0])
            english = _class_name(names, cls_id)
            if english not in LABELS:
                continue
            x1, y1, x2, y2 = [int(v) for v in box.xyxy[0].tolist()]
            found.append(
                {
                    "label": LABELS[english],
                    "english": english,
                    "confidence": float(box.conf[0]),
                    "box": [x1, y1, x2, y2],
                }
            )
        found.sort(key=lambda item: item["confidence"], reverse=True)
        return found

    def draw(self, frame, detections):
        if not detections:
            return frame
        image = Image.fromarray(cv2.cvtColor(frame, cv2.COLOR_BGR2RGB))
        draw = ImageDraw.Draw(image)
        width = frame.shape[1]
        font = self._font(max(16, width // 42))
        for det in detections:
            x1, y1, x2, y2 = det["box"]
            x1 = max(0, x1)
            y1 = max(0, y1)
            x2 = min(width - 1, x2)
            y2 = min(frame.shape[0] - 1, y2)
            draw.rectangle([x1, y1, x2, y2], outline=(255, 90, 52), width=3)
            caption = f"{_shape_arabic(det['label'])} {det['confidence'] * 100:.0f}%"
            left, top, right, bottom = draw.textbbox((0, 0), caption, font=font)
            text_w = right - left
            text_h = bottom - top
            label_top = y1 - text_h - 10
            if label_top < 0:
                label_top = y1 + 4
            draw.rectangle(
                [x1, label_top, x1 + text_w + 14, label_top + text_h + 8],
                fill=(255, 90, 52),
            )
            draw.text((x1 + 7, label_top + 2), caption, font=font, fill=(255, 255, 255))
        return cv2.cvtColor(np.asarray(image), cv2.COLOR_RGB2BGR)

    def _font(self, size):
        font = self._fonts.get(size)
        if font is None:
            font = _load_font(size)
            self._fonts[size] = font
        return font


detector = RodentDetector()
