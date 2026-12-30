"""Read a planning interval from a private replay; emit advisory motion candidates only."""
import argparse,json,subprocess
from collections import deque
from pathlib import Path
from PIL import Image
from .replay_move_check import reconcile
from .replay_move import compare
from .replay_move_vision import observe

SIZE=(852,480)

def frames(video,start,end,origin,fps):
    if not origin<=start<end or not 2<=fps<=30:raise ValueError('invalid PTS interval or sampling rate')
    cmd=['ffmpeg','-nostdin','-v','error','-ss',str((start-origin)/1000),'-i',str(video),'-t',str((end-start)/1000),'-an','-vf',f'fps={fps},scale=852:480','-pix_fmt','rgb24','-f','rawvideo','-']
    proc=subprocess.Popen(cmd,stdout=subprocess.PIPE);size=SIZE[0]*SIZE[1]*3;n=0
    try:
        while True:
            data=proc.stdout.read(size)
            if not data:break
            if len(data)!=size:raise IOError('truncated decoded frame')
            yield start+round(n*1000/fps),Image.frombytes('RGB',SIZE,data);n+=1
        if proc.wait()!=0 or not n:raise ValueError('video interval could not be decoded')
    finally:
        if proc.poll() is None:proc.kill()
        proc.stdout.close();proc.wait()


def scan(samples,params):
    history=deque(maxlen=5);recent=[];events=[];cuts=0;n=0; pulses=[]; segment=0; observations=[]
    for t,im in samples:
        n+=1;scene=im.crop((156,90,652,366)).resize((12,8),Image.Resampling.BOX).tobytes()
        if history and sum(abs(a-b) for a,b in zip(scene,history[-1][2]))/len(scene)>22:
            history.clear();recent.clear();cuts+=1;segment+=1
        grid=im.crop((232,197,612,309)).resize((48,16),Image.Resampling.BOX).convert('L').tobytes()
        history.append((t,observe(im),scene,grid))
        observations.append((t,segment,history[-1][1]))
        if len(history)<5:continue
        start,before,_,first=history[0];_,middle,_,mid=history[2];_,after,_,last=history[-1]
        # Require a transient board-wide overlay; a changed sprite alone is not drag evidence.
        transient=sum(min(abs(m-a),abs(m-b))>=8 for a,m,b in zip(first,mid,last))/len(mid)
        if transient>=.15:pulses.append((segment,history[2][0]))
        recent=[r for r in recent if t-r[0]<700]
        for pred in compare(before,after,params,middle):
            if any(same_move(pred,r) for _,r in recent):continue
            recent.append((t,pred));events.append(dict(segment=segment,before_ms=start,after_ms=t,**pred))
    gated=[e for e in events if any(seg==e['segment'] and e['before_ms']-200<=pt<=e['after_ms']+200 for seg,pt in pulses)]
    windows=[]
    for i,e in enumerate(gated):
        if not windows or e['segment']!=windows[-1]['segment'] or e['before_ms']>windows[-1]['end_ms']:
            windows.append(dict(segment=e['segment'],start_ms=e['before_ms'],end_ms=e['after_ms'],candidate_indices=[]))
        w=windows[-1];w['end_ms']=max(w['end_ms'],e['after_ms']);w['candidate_indices'].append(i)
        from bisect import bisect_left
        k=bisect_left(observations,e['after_ms'],key=lambda row:row[0]);e['state_check']=reconcile(e,observations[k:k+20],e['after_ms'],e['segment'])
        del e['segment']
    for w in windows:del w['segment']
    return dict(sampled_frames=n,scene_resets=cuts,candidates=gated,review_windows=windows)


def same_move(a,b):
    from math import dist
    def near(x,y):return x['area']==y['area'] and dist(x['xy'],y['xy'])<=22
    if a['action']!=b['action']:return False
    return (near(a['source'],b['source']) and near(a['target'],b['target'])) or (a['direction']=='unordered' and near(a['source'],b['target']) and near(a['target'],b['source']))

if __name__=='__main__':
    cli=argparse.ArgumentParser(description=__doc__);cli.add_argument('video',type=Path)
    for arg in ('start','end'):cli.add_argument('--'+arg+'-ms',required=True,type=int)
    cli.add_argument('--origin-ms',type=int,default=0);cli.add_argument('--fps',type=int,default=8);cli.add_argument('--out',required=True,type=Path)
    cli.add_argument('--checkpoint',type=Path,default=Path('reports/m5/replay-move-v1/checkpoint.json'));a=cli.parse_args()
    result=scan(frames(a.video,a.start_ms,a.end_ms,a.origin_ms,a.fps),json.loads(a.checkpoint.read_text()));a.out.parent.mkdir(parents=True,exist_ok=True);a.out.write_text(json.dumps(result,indent=2)+'\n')
