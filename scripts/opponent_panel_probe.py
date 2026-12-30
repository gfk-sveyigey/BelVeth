"""Private P1 recording, fixed 852x480 layout. Same-match calibrated label templates."""
import argparse
import json
import math
import subprocess
from pathlib import Path
from PIL import Image

TIMES = tuple(range(2, 68, 5))
CENTERS = (28,64,100,137,173,209,246,282)
# Local match aliases, not OCR names; own highlighted row is wider.
def label(im, row, own):
    y = CENTERS[row]
    x = 42 if own else 57
    # Only classify whether the particular 100 glyph pattern matches.
    return im.crop((x,y-3,x+(15 if own else 12),y+4)).convert('L')


def signature(im, row, own):
    y = CENTERS[row]
    if own:  # Own row hides name; use highlighted avatar.
        return im.crop((65,y-9,84,y+10)).convert('RGB')
    return im.crop((24,y-4,56,y+5)).convert('RGB')


def distance(a,b):
    data=zip(a.tobytes(),b.tobytes()); return math.sqrt(sum((x-y)**2 for x,y in data)/len(a.tobytes()))


def frame(video, second):
    raw=subprocess.check_output(['ffmpeg','-loglevel','error','-ss',str(second),'-i',str(video),'-frames:v','1','-vf','crop=100:320:752:60','-f','rawvideo','-pix_fmt','rgb24','-'])
    return Image.frombytes('RGB',(100,320),raw)


def read(im, calibration):
    rows = []
    for r in range(8):
        ds=sorted((distance(signature(im,r,i==3),signature(calibration,i,i==3)),i) for i in range(8))
        (d,i),(runner,_) = ds[:2]
        if d>36 or runner-d<4: return None
        hp = 100 if distance(label(im,r,i==3),label(calibration,i,i==3)) < 22 else None
        rows.append((i,hp))
    return rows if len(set(i for i,_ in rows))==8 else None


def evaluate(video):
    calibration=frame(video,2); records=[]
    for s in TIMES[1:]:
        # Manually checked full leaderboard except damage-tab (22,57) and dark transition (62).
        expected=s not in (22,57,62); rows=read(frame(video,s),calibration)
        records.append(dict(second=s,expected_readable=expected,output=rows))
    return dict(calibration_second=2,seconds_relative_to_clip=True,records=records,
                matched_rows=sum(sum(i==j and hp==100 for j,(i,hp) in enumerate(r['output'])) for r in records if r['expected_readable'] and r['output']),
                expected_rows=80, false_readable=sum(not r['expected_readable'] and r['output'] is not None for r in records))


if __name__=='__main__':
    cli=argparse.ArgumentParser();cli.add_argument('video',type=Path);print(json.dumps(evaluate(cli.parse_args().video),indent=2))
