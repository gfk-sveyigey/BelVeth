"""Recreate the original moving test patterns with a silent AAC audio track.

These fixtures test video-only passthrough without downloading external media.
Requires ffmpeg; generated assets belong only to verification, never the app.
"""
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parent
for name, size, offset, variable in [
    ("progressive720", "1280x720", 0, False),
    ("progressive-offset720", "1280x720", 0.5, False),
    ("progressive-vfr720", "1280x720", 0, True),
    ("progressive-low", "64x64", 0, False),
]:
    command = ["ffmpeg", "-y", "-v", "error"]
    if offset:
        command += ["-itsoffset", str(offset)]
    command += ["-f", "lavfi", "-i", f"testsrc2=size={size}:rate=25",
                "-f", "lavfi", "-i", "anullsrc=channel_layout=stereo:sample_rate=48000",
                "-map", "0:v:0", "-map", "1:a:0"]
    if variable:
        command += ["-vf", "select=not(mod(n\\,3))+not(mod(n\\,7))"]
    command += ["-t", str(2 + offset), "-fps_mode", "passthrough",
                "-c:v", "libx264", "-preset", "ultrafast", "-crf", "36", "-pix_fmt", "yuv420p",
                "-c:a", "aac", "-b:a", "32k", "-movflags", "+faststart",
                str(root / (name + ".mp4"))]
    subprocess.run(command, check=True)
