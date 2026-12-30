"""Fit appearance matcher on recorded training matches, score once per held-out group."""
import argparse,json
from math import hypot
from pathlib import Path
from .replay_move import compare

ROOT=Path('data/position')
def read(p):return json.loads(p.read_text())
def aligned(x,y):return x['area']==y['area'] and hypot(*(a-b for a,b in zip(x['xy'],y['xy'])))<=24

def correct(p,e):
    if p['action']!=e['action']:return False
    return (aligned(p['source'],e['from']) and aligned(p['target'],e['to'])) or (p['direction']=='unordered' and aligned(p['source'],e['to']) and aligned(p['target'],e['from']))

def evaluate(files,frames,params):
    rows=[]
    for f in files:
        d=read(ROOT/f); obs=frames[Path(f).stem]
        for e in d['events']:
            a,b=[obs[str(e[k])] for k in ('before_ms','after_ms')];pred=compare(a,b,params,obs.get(str(e.get("during_ms"))))
            rows.append(dict(match=d['match_id'],before_ms=e['before_ms'],after_ms=e['after_ms'],expected=e['action'],predictions=pred,hit=any(correct(p,e) for p in pred),extra=sum(not correct(p,e) for p in pred)))
    return dict(windows=len(rows),hits=sum(r['hit'] for r in rows),extra=sum(r['extra'] for r in rows),rows=rows)

def run(out):
    split=read(ROOT/'split-v1.json'); frames=read(ROOT/'visual-v1.json'); choices=[]
    for mc in (0,3,6,10,16):
        for cutoff in (20,32,48,64,100,160):
            for feature in ("raw","mean","chroma"):
                p=dict(move_cost=mc,max_cost=cutoff,feature=feature);v=evaluate(split['train'],frames,p);choices.append(((v['hits'],-v['extra']),p,v))
    _,p,fit=max(choices,key=lambda row:row[0]); test=evaluate(split['holdout'],frames,p)
    out.mkdir(exist_ok=True,parents=True)
    for name,value in [('checkpoint',p),('metrics',dict(train=fit,holdout=test))]:
        (out/(name+'.json')).write_text(json.dumps(value,indent=2)+'\n')
    (out/'report.md').write_text(f'''# 真实录像：移动识别验收\n\n输入是已知窗口的前后画面观测，标有中间证据帧的窗口另提供该帧，不提供英雄名、起点、终点或动作类别。检测绿色血条并抽取其下方 3×4 色块，再匹配变化；互换只核对无序的两个端点。以训练局选择颜色表示、位移代价和拒识阈值。开发过程中已查看该留出局的阶段性结果，不能作为未触碰的最终盲测。\n\n|划分|动作窗口|类型及双端点均命中（24 像素内）|未匹配该窗口标注的输出数|\n|---|---:|---:|---:|\n|训练|{fit['windows']}|{fit['hits']}|{fit['extra']}|\n|整局留出|{test['windows']}|{test['hits']}|{test['extra']}|\n\n留出为红莲 12 月 29 日同一局的四次移到空格；最后两窗重叠，额外输出未必是假动作。没有跨局验证互换类别。两帧静止不能证明有拖动，未确认的同格操作不报。未测整段录像的事件召回、准确格号、换位收益或线上操作，不晋级实战。\n''')

if __name__=='__main__':
    cli=argparse.ArgumentParser();cli.add_argument('--out',type=Path,required=True);run(cli.parse_args().out)
