"""检查 M0 候选记录完整性；不能替代人工授权与画面核验。"""
import json
import sys
from pathlib import Path


def missing(record):
    fields = ("video_id", "match_id", "player", "patch", "permission_evidence")
    gaps = [k for k in fields if not isinstance(record.get(k), str) or not record[k].strip()]
    points = record.get("clean_frame_checks_ms")
    if not (isinstance(points, list) and all(type(n) is int and n >= 0 for n in points)
            and len(set(points)) >= 3):
        gaps.append("clean_frame_checks_ms")
    return gaps


if __name__ == "__main__":
    gaps = missing(json.loads(Path(sys.argv[1]).read_text()))
    print("待补：" + ", ".join(gaps) if gaps else "记录完整；仍需人工复核。")
    sys.exit(int(bool(gaps)))
