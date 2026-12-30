"""Frozen P1 templates; count event-level time overlaps without using clip names as labels."""
import argparse
import json
from pathlib import Path
from .sidebar_events import read_frames, templates, probe

# Inclusive, manually reviewed visible windows; row-owner aliases independent of template availability.
TRUTH={1075: [], 1225: [('blue','star',0,0),('pink','star',0,3),('pink','star',6,19)],
       1450: [('pink','star',0,5),('gold','star',5,17),('gold','star',28,39)]}


def score(expected, predicted):
    claimed=set(); duplicate=false=0
    for event in predicted:
        matches=[i for i,(player,kind,a,b) in enumerate(expected)
                 if (player,kind)==(event['player'],event['kind']) and a<=event['last'] and event['first']<=b]
        free=next((i for i in matches if i not in claimed),None)
        if free is not None: claimed.add(free)
        elif matches: duplicate+=1
        else: false+=1
    return dict(matched=len(claimed), missed=len(expected)-len(claimed), duplicate=duplicate, false=false)


def evaluate(folder):
    bank=templates(read_frames(folder/'1375.mp4')); result={}
    for anchor,truth in TRUTH.items():
        row=probe(read_frames(folder/f'{anchor}.mp4'), bank)
        result[anchor]=dict(**row,truth=truth,**score(truth,row['events']))
    return result


if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('clips',type=Path);print(json.dumps(evaluate(p.parse_args().clips),indent=2,ensure_ascii=False))
