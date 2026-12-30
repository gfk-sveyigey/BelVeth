"""Estimate deployed count from the planning watermark, never from predicted board occupancy."""
import argparse,json
from collections import Counter
from pathlib import Path
from scripts.m2_video_learning import dist

ROOT=Path('data/m2')
def read(name):return json.loads((ROOT/name).read_text())

def estimate(model,feature,own_planning):
    if not own_planning or len(feature)!=140:return None
    scores=sorted((min(dist(feature,x) for x in vectors),int(label)) for label,vectors in model['bank'].items())
    (d,y),(second,_) = scores[:2]
    return y if d<=model['limit'] and d<second*.85 else None

def fit(rows):
    bank={};within=[]
    for _,x,y in rows:bank.setdefault(str(y),[]).append(x)
    # Cross-match same-count examples from different games only. No P3 tuning.
    for part,x,y in rows:
        matches=[dist(x,z) for other,z,label in rows if part!=other and y==label]
        if matches:within.append(min(matches))
    return dict(bank=bank,limit=sorted(within)[len(within)//2])

def run(out):
    keyed={(r['part'],r['pts_ms']):r for f in ('observations-v1.json','phase-train.json') for r in read(f)}
    train=[]
    for r in read('grid-train.json'):
        o=keyed[r['part'],r['pts_ms']];assert o['labels']['phase']=='planning' and set(r['grid'])<={'0','1'}
        train.append((r['part'],o['features']['phase'],r['grid'].count('1')))
    model=fit(train);results=[]
    for r in read('p3-events.json'):
        if not r['grid'] or r['labels'].get('phase')!='planning':continue
        pred=estimate(model,r['features']['phase'],True);results.append(dict(ms=r['pts_ms'],round=r['labels']['round'],expected=r['grid'].count('1'),predicted=pred))
    hits=sum(v['predicted']==v['expected'] for v in results);unknown=sum(v['predicted'] is None for v in results)
    majority=Counter(y for _,_,y in train).most_common(1)[0][0];base=sum(r['expected']==majority for r in results)
    out.mkdir(parents=True,exist_ok=True)
    for key,val in [('checkpoint',model),('metrics',dict(training_frames=len(train),rows=results,correct=hits,unknown=unknown,wrong=len(results)-hits-unknown,majority=majority,baseline_hits=base))]:
        (out/(key+'.json')).write_text(json.dumps(val,indent=1)+'\n')
    (out/'report.md').write_text(f'# 上场人数：真实录像水印检验\n\n仅使用备战画面中央人口水印区域的边缘特征，不输入棋盘、格位、回合编号或时间戳。P1/P2 共 {len(train)} 个监督帧；标签取自人工审核的完整棋盘。只覆盖上场数 1、2、3，不是任意人数的数字 OCR，也不输出人口上限。\n\nP3 留出对局的两个回合、{len(results)} 个可核实帧：正确 {hits}，错误 {len(results)-hits-unknown}，拒识 {unknown}。训练集多数类恒猜 {majority}，在这些帧中命中 {base} 次。六帧真实上场数都为 2，不能证明能读出人数变化。\n\n本版只记录预测，不以它推导全盘空格；需独立对局中更多不同人数、非备战视角和遮挡负例才能启用。\n')

if __name__=='__main__':
    cli=argparse.ArgumentParser();cli.add_argument('--out',type=Path,required=True);run(cli.parse_args().out)
