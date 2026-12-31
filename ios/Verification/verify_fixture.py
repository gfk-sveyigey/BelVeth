import json
import subprocess
import sys
from pathlib import Path

directory = Path(sys.argv[1])
path = directory / "local-fixture.mp4"
probe = json.loads(subprocess.check_output([
    "ffprobe", "-v", "error", "-show_streams", "-show_frames",
    "-show_entries", "stream=codec_name,codec_type,width,height:frame=pts_time",
    "-of", "json", str(path),
]))
streams = probe["streams"]
assert len(streams) == 1
assert tuple(streams[0][key] for key in ("codec_name", "codec_type", "width", "height")) == (
    "h264", "video", 640, 360,
)
pts_ms = [round(float(frame["pts_time"]) * 1000) for frame in probe["frames"]]
task = json.loads((directory / "local-task.json").read_text())
requested = [frame["time_ms"] for frame in task["frames"]]
assert pts_ms == requested[:4] == [0, 500, 1000, 1500]
assert all(abs(requested[4] - pts) > 25 for pts in pts_ms)
assert requested[5] == 2000
hashes = subprocess.check_output([
    "ffmpeg", "-v", "error", "-i", str(path), "-f", "framehash", "-",
], text=True).splitlines()
assert len({line.split(",")[-1] for line in hashes if not line.startswith("#")}) == 4
print("Fixture: one silent AVC video, four distinct frames, four known PTS and two failure requests")
