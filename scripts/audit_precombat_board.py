import io,json,subprocess
from collections import Counter
from pathlib import Path
from PIL import Image
from .precombat_board import from_image,summarize,bench
from .m2_video_learning import nearest


def audit():
    read=lambda f:json.loads(Path(f).read_text());m=read('reports/m2/multigame/checkpoint.json');bank=m['vision']['bench']; stamps=[450446,451046,451646];frames=[]
    avatar=[(375,190,446,260),(327,190,398,262),(327,190,398,262)]
    for t,mask in zip(stamps,avatar):
        b=subprocess.check_output(['ffmpeg','-v','error','-ss',str((t-410546)/1000),'-i','data/private/m0-P1-410546.mp4','-frames:v','1','-f','image2pipe','-c:v','png','-']);frames.append(from_image(Image.open(io.BytesIO(b)).convert('RGB'),bank,[mask]))
    s=summarize(frames,True,3,[0]);truth='0000100'+'0000000'*2+'0000011';actual_bench='?11100000'
    # Archived P3 frames lack a separate confirmed population read. Do not fabricate empties.
    rows=[]; totals=Counter(); prev=None
    for r in read('data/m2/p3-events.json'):
        if r['labels'].get('phase')!='planning' or not r['grid'] or not r['labels'].get('visible'):prev=None;continue
        raw=(''.join('1' if nearest(m['gridbank'],v)=='1' else '?' for v in r['grid_features']),bench(bank,r['features']['bench']))
        if prev and prev[0]['labels']['round']==r['labels']['round'] and 0<r['pts_ms']-prev[0]['pts_ms']<=1500:
            board,seats=summarize([prev[1],raw],True); expected=r['grid']+r['labels']['bench'];pred=board+seats
            stats=Counter(('unknown' if p=='?' else 'miss' if p=='0' and y=='1' else 'false_occupied' if p=='1' and y=='0' else 'correct') for p,y in zip(pred,expected) if y in '01');totals.update(stats);rows.append(dict(pts_ms=r['pts_ms'],board=board,bench=seats,counts=stats,all_exact=pred==expected))
        prev=(r,raw)
    return dict(p1=dict(round='1-4',pts_ms=stamps,reviewed_fielded=3,reviewed_avatar_masks=avatar,board=s[0],bench=s[1],truth_board=truth,truth_bench=actual_bench,board_exact=s[0]==truth),p3=dict(scope='planning pairs, not round endings; archived features only',counts=totals,rows=rows))

if __name__=='__main__':print(json.dumps(audit(),indent=2))
