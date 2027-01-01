"""Read-only YOLO26 Detect adapter with explicit source-pixel layout calibration."""
from dataclasses import dataclass
from math import dist, isfinite
from pathlib import Path


@dataclass(frozen=True)
class Detection:
    xyxy: tuple[float, float, float, float]
    confidence: float
    class_id: int
    label: str

    @property
    def feet_proxy(self) -> tuple[float, float]:
        """Box bottom midpoint, an estimate until calibrated against foot labels."""
        left, _, right, bottom = self.xyxy
        return (left + right) / 2, bottom


@dataclass(frozen=True)
class Slot:
    area: str
    index: int
    center: tuple[float, float]
    radius: float


@dataclass(frozen=True)
class Layout:
    image_size: tuple[int, int]
    slots: tuple[Slot, ...]
    excluded: tuple[tuple[int, int, int, int], ...] = ()

    def locate(self, point: tuple[float, float]) -> Slot | None:
        x, y = point
        if any(left <= x <= right and top <= y <= bottom
               for left, top, right, bottom in self.excluded):
            return None
        candidates = [slot for slot in self.slots if dist(point, slot.center) <= slot.radius]
        return candidates[0] if len(candidates) == 1 else None


class Yolo26Detector:
    def __init__(self, weights: Path, *, device: str = "cpu", imgsz: int = 640,
                 confidence: float = 0.25):
        if not weights.is_file():
            raise FileNotFoundError(weights)
        from ultralytics import YOLO

        self._model = YOLO(str(weights))
        if self._model.task != "detect":
            raise ValueError("expected a YOLO Detect checkpoint")
        self._options = dict(device=device, imgsz=imgsz, conf=confidence, verbose=False)

    @property
    def class_names(self):
        return dict(self._model.names)

    def detect(self, image) -> list[Detection]:
        rgb = image.convert("RGB")
        result = self._model.predict(rgb, **self._options)[0]
        if tuple(result.orig_shape) != rgb.size[::-1]:
            raise ValueError("result coordinates do not refer to the input image")
        detections = []
        for box, confidence, class_id in zip(result.boxes.xyxy.cpu().tolist(),
                                             result.boxes.conf.cpu().tolist(),
                                             result.boxes.cls.cpu().tolist()):
            left, top, right, bottom = box
            if not all(map(isfinite, (*box, confidence))):
                continue
            if 0 <= left < right <= rgb.width and 0 <= top < bottom <= rgb.height:
                index = int(class_id)
                detections.append(Detection(tuple(box), confidence, index, result.names[index]))
        return detections


def locate_units(detections: list[Detection], image_size: tuple[int, int],
                 layout: Layout | None, *, unit_class_ids: frozenset[int]
                 ) -> list[tuple[Detection, Slot | None]]:
    """Use a caller-confirmed layout and checkpoint-specific TFT class allowlist.

    An unmapped or multiply claimed grid slot stays unknown. The detection and
    its source-pixel box remain available for inspection.
    """
    from collections import Counter

    calibration = layout if layout and layout.image_size == image_size else None
    candidates = [(box, calibration.locate(box.feet_proxy) if calibration else None)
                  for box in detections if box.class_id in unit_class_ids]
    counts = Counter((slot.area, slot.index) for _, slot in candidates if slot)
    return [(box, slot if slot and counts[slot.area, slot.index] == 1 else None)
            for box, slot in candidates]
