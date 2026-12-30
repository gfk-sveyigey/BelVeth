"""P1 two-player pilot. Read visible HP templates independently of avatar identity."""
import argparse
import json
from pathlib import Path
from PIL import Image
from .opponent_panel_probe import distance

# Manually annotated anchors; None = not transcribed, not a zero HP label.
LABELS = {1545: [('blue', None), ('bronze',75)], 1600: [('bronze',75),('blue',None)],
          1675: [('bronze',75),('blue',67)],1720: [('bronze',67),('blue',54)],
          1750: [('bronze',67),('blue',54)],1825: [('bronze',59),('blue',54)],
          1860: [('bronze',59),('blue',54)]}
CAL = (1545,1720,1825)


def patches(folder, anchor):
    with Image.open(folder/f'{anchor}-1.png') as im:
        for y in (88,124):
            yield (im.crop((828,y-7,841,y+7)).convert('RGB'),
                   im.crop((810,y-3,822,y+4)).convert('L'))


def closest(patch, bank, limit):
    d, label = min((distance(patch, ref), label) for label, ref in bank)
    return label if d <= limit else None


def evaluate(folder):
    ids=[]; digits=[]
    for t in CAL:
        for (uid,hp),(face,text) in zip(LABELS[t],patches(folder,t)):
            if t==1545: ids.append((uid,face))
            if hp is not None: digits.append((hp,text))
    records=[]
    for t, labels in LABELS.items():
        if t in CAL: continue
        for row,((uid,hp),(face,text)) in enumerate(zip(labels,patches(folder,t)),1):
            records.append(dict(anchor=t,row=row,expected_id=uid,expected_hp=hp,
                                predicted_id=closest(face,ids,65),predicted_hp=closest(text,digits,24)))
    return dict(calibration=list(CAL), records=records, id_correct=sum(r['expected_id']==r['predicted_id'] for r in records),
                hp_labeled=sum(r['expected_hp'] is not None for r in records),both_correct=sum(r['expected_hp'] is not None and r['expected_hp']==r['predicted_hp'] and r['expected_id']==r['predicted_id'] for r in records))


if __name__=='__main__':
    parser=argparse.ArgumentParser(); parser.add_argument('frames',type=Path)
    print(json.dumps(evaluate(parser.parse_args().frames),indent=2))
