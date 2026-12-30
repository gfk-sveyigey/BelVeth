"""Build a deterministic, match-grouped inventory; no frame extraction or training."""
import argparse,csv,hashlib,json
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]

def build(catalog,root=ROOT):
    if catalog["version"]!=1 or catalog["rules"]!=json.loads((root/"data/m1/rules-v1.json").read_text())["id"]:
        raise ValueError("unsupported version")
    splits=catalog["splits"]
    if set(catalog["videos"].values())-splits.keys() or set(splits.values())-{"train","validation","test"}:
        raise ValueError("unassigned group or unknown split")
    records={}
    for a in catalog["assets"]:
        path=root/a["path"]
        if hashlib.sha256(path.read_bytes()).hexdigest()!=a["sha256"]:
            raise ValueError("changed asset: "+a["path"])
        group=catalog["videos"][a["video"]]
        if a["task"]=="policy":
            if a["eligible"]:
                raise ValueError("unverified tournament rules")
            continue
        if a["task"]!="slot" or not a["eligible"]:
            raise ValueError("unexpected asset")
        # Input timestamps reference the same timeline; unaligned copies cannot
        # be frame-deduplicated merely by assigning a group.
        if a["video"]!="BV1xK2kzwE2a":
            raise ValueError("map repost timestamps to canonical P1 before ingestion")
        for r in csv.DictReader(path.read_text().splitlines()):
            key=(group,int(r["pts_ms"]),int(r["slot"]))
            val=(float(r["brightness"]),float(r["contrast"]),int(r["occupied"]))
            if not (0<=key[2]<5 and key[1]>=0 and val[2] in (0,1)):
                raise ValueError("invalid observation")
            if records.setdefault(key,val)!=val:
                raise ValueError("conflicting labels/features")
    return [{"group":g,"split":splits[g],"pts_ms":t,"slot":i,"brightness":v[0],
             "contrast":v[1],"occupied":v[2]} for (g,t,i),v in sorted(records.items())]

if __name__=="__main__":
    rows=build(json.loads((ROOT/"data/m1/catalog-v1.json").read_text()))
    content="".join(json.dumps(r,sort_keys=True)+"\n" for r in rows)
    p=argparse.ArgumentParser();p.add_argument("--output",type=Path);args=p.parse_args()
    if args.output:args.output.write_text(content)
    print(len(rows),hashlib.sha256(content.encode()).hexdigest())
