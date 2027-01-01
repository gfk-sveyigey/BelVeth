"""Map game-specific detections to single-frame observations and identity candidates."""
from PIL import Image

from scripts.yolo26_localization import Yolo26Detector


class YoloUnits:
    """Load YOLO26s Detect and require explicit TFT detection classes."""
    def __init__(self, weights):
        if not weights.is_file():
            raise ValueError(f"missing YOLO weights: {weights}")
        self.model = Yolo26Detector(weights)
        self.status = ("loaded" if set(self.model.class_names.values()) == {"board_unit", "bench_unit"}
                       else "unsupported_classes")
        self.identity = None

    def __call__(self, image, regions):
        if self.status != "loaded":
            raise ValueError("this checkpoint has no TFT positioning contract")
        from scripts.train_unit_appearance import SIZE, model, top
        import numpy as np
        import torch

        if self.identity is None:
            with np.load("reports/m2/unit-reference-v1/appearance-cpu.npz", allow_pickle=False) as data:
                ids = list(data["class_ids"])
                net = model(len(ids))
                net.load_state_dict({key: torch.from_numpy(data[key]) for key in net.state_dict()})
            self.identity = ids, net.eval()
        ids, net = self.identity
        observations = []
        for detection in self.model.detect(image):
            label = detection.label
            area = "board" if label == "board_unit" else "bench"
            if regions[area]["visibility"] != "visible":
                continue
            left, upper, right, lower = detection.xyxy
            foot = detection.feet_proxy
            zone = regions[area]["box"]
            if not (zone[0] <= foot[0] < zone[2] and zone[1] <= foot[1] <= zone[3]):
                continue
            box = [left, upper, right, lower]
            crop = image.crop(tuple(round(value) for value in box))
            if min(crop.size) <= 0:
                continue
            pixels = np.asarray(crop.resize((SIZE, SIZE), Image.Resampling.BILINEAR))[None]
            candidates = [ids[i] for i in top(net, pixels)[0, :5]]
            observations.append(dict(area=area, box=box, foot_estimate=foot,
                                     score=detection.confidence,
                                     identity=dict(status="unknown", candidates=candidates)))
        return observations
