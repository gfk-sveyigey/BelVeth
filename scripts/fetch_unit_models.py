"""Restore pinned model assets into ignored private storage; verify manifest hashes."""
import hashlib
import json
import subprocess
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor

ROOT=Path(__file__).resolve().parents[1]


def fetch(row):
    dest=ROOT/'data/private/models19'/(row['id']+'.glb')
    dest.parent.mkdir(exist_ok=True, parents=True)
    if dest.exists() and hashlib.sha256(dest.read_bytes()).hexdigest()==row['sha256']: return
    data=subprocess.check_output(['curl','-fsSL','--retry','2','--max-time','60',row['url']])
    if data[:4]!=b'glTF' or hashlib.sha256(data).hexdigest()!=row['sha256']:
        raise ValueError('Asset differs from pinned model: '+row['id'])
    dest.write_bytes(data)


if __name__=='__main__':
    rows=json.loads((ROOT/'data/identity/models-19.2.json').read_text(encoding="utf-8"))['units']
    with ThreadPoolExecutor(6) as pool: list(pool.map(fetch,rows))
    print(f'{len(rows)} model hashes verified')
