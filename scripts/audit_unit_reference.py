"""Evaluate reference retrieval; separate new match evaluation and development crops."""
import json
from pathlib import Path
import numpy as np
from PIL import Image
from scripts.unit_reference_match import rank


def evaluate(root):
    m=json.loads((root/'data/identity/v1.json').read_text()); output=[]
    with np.load(root/'data/private/unit-reference-bank.npz',allow_pickle=False) as b:
        arrays=dict(b)
        for row in m['samples']:
            split=m['matches'][row.get('match_key',str(row['part']))]['split']; sid=row['sample_id']
            path=root/'data/private/identity-v1'/split/(sid+'.png')
            ranking=rank(Image.open(path),**arrays); ids=[i for i,_ in ranking]
            output.append(dict(sample=sid,split=split,area=row['area'],view=row['view'],truth=row['hero_id'],
                top5=ids[:5],rank=(ids.index(row['hero_id'])+1) if row['hero_id'] else None))
    return output


if __name__=='__main__': print(json.dumps(evaluate(Path(__file__).resolve().parents[1]),indent=2))
