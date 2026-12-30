"""Evaluate frozen weights on another game's labelled frames, without fitting."""
import argparse,json
from pathlib import Path
from m2_video_learning import evaluate

if __name__ == "__main__":
    cli=argparse.ArgumentParser()
    cli.add_argument("checkpoint",type=Path)
    cli.add_argument("output",type=Path)
    args=cli.parse_args()
    rows=json.loads(Path("data/m2/p3-audit.json").read_text())
    assert all(r["part"]=="p3" for r in rows)
    result=evaluate(json.loads(args.checkpoint.read_text()),rows)
    args.output.write_text(json.dumps(result,ensure_ascii=False,indent=2)+"\n")
    print(result["fields"])
