"""Conservative single-row HP proposal; unknown must not append a history event."""
import argparse
import json
from pathlib import Path
from PIL import Image
from .panel_rank_swap import CAL, LABELS, patches, closest, distance


def read_hp(patch, bank, limit=21, margin=6):
    by_value = {}
    for hp, reference in bank:
        d = distance(patch, reference)
        by_value[hp] = min(d, by_value.get(hp, float('inf')))
    ranked = sorted((d, hp) for hp, d in by_value.items())
    if len(ranked) < 2 or ranked[0][0] > limit or ranked[1][0]-ranked[0][0] < margin:
        return None
    return ranked[0][1]


def observation(player, pts, hp):
    return None if player is None or hp is None else (player, pts, hp)


def evaluate(folder):
    bank = [(hp,t) for a in CAL for (_,hp),(_,t) in zip(LABELS[a],patches(folder,a)) if hp is not None]
    cases=[]
    for a in (1600,1675,1750,1860):
        for row,(_,hp) in enumerate(LABELS[a]):
            cases.append((a,1,row,hp,'known' if hp is not None else 'unclear'))
    # Second frames manually reviewed: neither row has an in-bank value in these anchors.
    for a in (550,700,810,1300,2050,2125,2200,2275):
        for row in range(2): cases.append((a,2,row,None,'out_of_bank'))
    for row in range(2): cases.append((625,2,row,None,'wrong_panel'))
    records=[]
    for a,n,row,expected,group in cases:
        y=(88,124)[row]
        with Image.open(folder/f'{a}-{n}.png') as im: text=im.crop((810,y-3,822,y+4)).convert('L')
        records.append(dict(anchor=a,frame=n,row=row+1,group=group,expected=expected,
                            before=closest(text,bank,24),after=read_hp(text,bank)))
    return records


if __name__=='__main__':
    parser=argparse.ArgumentParser();parser.add_argument('frames',type=Path)
    print(json.dumps(evaluate(parser.parse_args().frames),indent=2))
