"""Use three manually inspected frames of the private M0 clip; never export pixels."""
import csv
from pathlib import Path
import subprocess
import tempfile
from PIL import Image, ImageStat

def main():
    frames = [(60,412546,"01010"), (715,434379,"11111"), (750,435546,"10111")]
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(["ffmpeg","-v","error","-i","data/private/m0-P1-410546.mp4",
                        "-vf","select='eq(n,60)+eq(n,715)+eq(n,750)'","-fps_mode","vfr",
                        tmp+"/%d.png"],check=True)
        with Path("data/perception/m0-slots.csv").open("w",newline="") as f:
            writer=csv.writer(f)
            writer.writerow(["pts_ms","slot","brightness","contrast","occupied"])
            for j,(_,ms,labels) in enumerate(frames,1):
                with Image.open(f"{tmp}/{j}.png") as im:
                    assert im.size==(852,480)
                    for i,label in enumerate(labels):
                        x=215+90*i
                        stat=ImageStat.Stat(im.crop((x+5,417,x+75,457)).convert("L"))
                        writer.writerow([ms,i,round(stat.mean[0],4),round(stat.stddev[0],4),label])
if __name__=="__main__":
    main()
