"""Paired real-encode occupancy comparison. No fitting or changed colour thresholds."""
import io,json,subprocess,math
from pathlib import Path
from PIL import Image
from .precombat_board import bench,from_image,summarize,CELLS,BENCH


def native(im,mask,bank):
    sx=im.width/852;sy=im.height/480;px=im.load();runs=[];bars=[]
    for y in range(math.ceil(110*sy),int(328*sy)+1):
        start=None
        for x in range(math.ceil(145*sx),int(657*sx)+2):
            r,g,b=px[x,y];green=g>70 and g>r*1.28 and g>b*1.29 and x<=int(657*sx)
            if green and start is None:start=x
            if not green and start is not None:
                w=(x-start)/sx;mid=(x+start)//2;start=None
                if not 14<=w<=43:continue
                if w<22 and min(sum(px[mid+round(dx*sx),k][1] for dx in (-5,0,5))/3 for k in range(y-round(4*sy),y))>px[mid,y][1]-46:continue
                runs.append((mid,y))
    for x,y in runs:
        if not any(abs(x-a)<7*sx and abs(y-b)==round(sy) for a,b in runs):continue
        if not any(abs(x-a)<11*sx and abs(y-b)<6*sy for a,b in bars):bars.append((x,y))
    found=set()
    for x,y in bars:
        a,b=x/sx,y/sy+24
        if y/sy>=300 or mask[0]<=a<=mask[2] and mask[1]<=b<=mask[3]:continue
        j=min(range(28),key=lambda i:math.dist((a,b),CELLS[i]));
        if math.dist((a,b),CELLS[j])<=21:found.add(j)
    features=[]
    for x,y in BENCH:
        def crop(l,t,r,b):return im.crop(tuple(round(z*s) for z,s in zip((l,t,r,b),(sx,sy,sx,sy))))
        patch=crop(x-24,y-32,x+24,y);rgb=patch.load();line=max(sum(g>75 and g>1.18*r and g>1.24*b for r,g,b in (rgb[i,k] for i in range(patch.width))) for k in range(patch.height))
        colors=crop(x-20,y-25,x+20,y+17).resize((2,2),Image.Resampling.BOX)
        features.append([round(line/patch.width,3)]+[round(v/255,3) for v in colors.tobytes()])
    return ''.join('1' if i in found else '?' for i in range(28)),bench(bank,features)


def run():
    ref=json.loads(Path('reports/m5/precombat-v1/audit.json').read_text())['p1'];bank=json.loads(Path('reports/m2/multigame/checkpoint.json').read_text())['vision']['bench'];result={}
    for mode in ['480','720_resized','720_native']:
        lo=mode=='480';path='data/private/'+('m0-P1-410546.mp4' if lo else 'p1-720-check.mkv');origin=410546 if lo else 445546;rows=[]
        for t,mask in zip(ref['pts_ms'],ref['reviewed_avatar_masks']):
            raw=subprocess.check_output(['ffmpeg','-v','error','-ss',str((t-origin-5)/1000),'-i',path,'-frames:v','1','-f','image2pipe','-c:v','png','-']);im=Image.open(io.BytesIO(raw)).convert('RGB')
            if mode=='720_resized':im=im.resize((852,480),Image.Resampling.LANCZOS)
            rows.append(native(im,mask,bank) if mode=='720_native' else from_image(im,bank,[mask]))
        summary=summarize(rows,True,3,[0]);counts=[sum(p=='1' and y=='1' for p,y in zip(board,ref['truth_board'])) for board,_ in rows];result[mode]=dict(raw=rows,board_hits_by_frame=counts,board_false_occupied=sum(p=='1' and y=='0' for board,_ in rows for p,y in zip(board,ref['truth_board'])),summary=summary,correct_visible=sum(p==y for p,y in zip(''.join(summary),ref['truth_board']+ref['truth_bench']) if y!='?'))
    return dict(pts_ms=ref['pts_ms'],results=result)

if __name__=='__main__':print(json.dumps(run(),indent=2))
