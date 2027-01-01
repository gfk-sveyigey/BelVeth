"""PP-OCRv5 Mobile recognition for caller-verified numeric HUD and shop crops."""
import os
from pathlib import Path
import re

from PIL import Image, ImageOps


FIELDS = {"gold", "xp", "cost", "xp_price", "level", "hp"}


def parse_numeric(field, text):
    """Return a normalized value or None when the complete text is invalid."""
    if field not in FIELDS:
        raise ValueError(f"unsupported OCR field: {field}")
    text = text.strip()
    if field == "xp":
        match = re.fullmatch(r"([0-9]{1,3})\s*/\s*([0-9]{1,3})", text)
        if match:
            current, threshold = map(int, match.groups())
            if 0 <= current <= threshold and threshold > 0:
                return {"current": current, "threshold": threshold}
        return None
    pattern = r"([0-9]{1,2})\s*级?" if field == "level" else r"([0-9]{1,3})"
    match = re.fullmatch(pattern, text)
    if not match:
        return None
    value = int(match[1])
    bounds = {"level": (1, 15), "cost": (0, 20), "xp_price": (0, 20), "gold": (0, 999), "hp": (0, 999)}
    lower, upper = bounds[field]
    return value if lower <= value <= upper else None


class MobileOCR:
    """Load explicit local weights once and keep visibility and ROI ownership external."""

    def __init__(self, model_dir, *, min_score=0.70, cpu_threads=2):
        model_dir = Path(model_dir)
        if not model_dir.is_dir():
            raise ValueError(f"missing PP-OCRv5 Mobile model directory: {model_dir}")
        if not 0 <= min_score <= 1:
            raise ValueError("min_score must be between 0 and 1")
        os.environ.setdefault("PADDLE_PDX_DISABLE_MODEL_SOURCE_CHECK", "True")
        from paddleocr import TextRecognition

        self.min_score = min_score
        self.reader = TextRecognition(
            model_name="PP-OCRv5_mobile_rec", model_dir=str(model_dir), device="cpu",
            enable_mkldnn=False, cpu_threads=cpu_threads,
        )

    def inspect(self, requests):
        """Accept ordered (PIL crop, field) pairs and return value, text, score per crop."""
        import numpy as np

        arrays = []
        fields = []
        for crop, field in requests:
            if field not in FIELDS | {"shop_name"} or min(crop.size) <= 0:
                raise ValueError(f"invalid OCR crop or field: {field}")
            rgb = crop.convert("RGB")
            if field == "hp":
                pixels = np.asarray(rgb)
                bright = pixels.min(axis=2)
                ink = (pixels.max(axis=2) - bright <= 54) & (bright >= 108)
                rgb = Image.fromarray(np.where(ink, bright, 0).astype(np.uint8)).convert("RGB")
            enlarged = rgb.resize((rgb.width * 3, rgb.height * 3), Image.Resampling.BICUBIC)
            padded = ImageOps.expand(enlarged, border=4, fill="black")
            arrays.append(np.asarray(padded)[:, :, ::-1].copy())
            fields.append(field)
        if not arrays:
            return []

        readings = []
        for field, result in zip(fields, self.reader.predict(arrays, batch_size=len(arrays)), strict=True):
            text = result["rec_text"]
            score = float(result["rec_score"])
            value = None
            if score >= self.min_score:
                value = text.strip() if field == "shop_name" else parse_numeric(field, text)
            readings.append({"value": value, "text": text, "score": score})
        return readings

    def __call__(self, crop, field):
        """Read one crop through the single-frame observer's OCR callback contract."""
        return self.inspect([(crop, field)])[0]["value"]
