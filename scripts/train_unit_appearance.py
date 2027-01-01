"""CPU appearance classifier for localized crops, never a full-board detector.
Train: python3 -m scripts.train_unit_appearance --train ; infer: --crop PATH
"""
import argparse
import json
from pathlib import Path
import numpy as np
from PIL import Image, ImageEnhance, ImageOps
import torch
from torch import nn

ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'reports/m2/unit-reference-v1'
SIZE=32
SEED=192


def model(n):
    blocks=[]; ch=3
    for width in (24,40,64):
        blocks.extend([nn.Conv2d(ch,width,3,padding=1,bias=False),nn.BatchNorm2d(width),nn.ReLU(),nn.MaxPool2d(2)])
        ch=width
    return nn.Sequential(*blocks,nn.Flatten(),nn.Linear(64*4*4,144),nn.ReLU(),nn.Dropout(.15),nn.Linear(144,n))


def tensor(a): return torch.from_numpy(a if a.flags.writeable else a.copy()).permute(0,3,1,2).float().div_(127.5).sub_(1.)


def synth(im, rng):
    # Vary board appearance without using a single holdout frame as background.
    palette=np.array([[112,154,145],[131,144,161],[145,119,111],[85,85,148],[128,110,155],[62,102,121],[155,143,105]])
    base=palette[rng.integers(len(palette))]+rng.normal(0,20,(1,1,3)); bg=np.clip(base+rng.normal(0,9,(4,4,3)),0,255).astype('uint8')
    back=Image.fromarray(bg).resize((SIZE,SIZE),Image.Resampling.BILINEAR).convert('RGBA')
    if rng.integers(2):im=ImageOps.mirror(im)
    # Fit a noisy rectangle; preserve the unit silhouette and avoid a fixed scale.
    h=int(rng.uniform(.69,1.12)*SIZE); w=int(min(1.2*SIZE,h*im.width/im.height*rng.uniform(.82,1.2)))
    if w<1:w=1
    obj=im.resize((w,h),Image.Resampling.BILINEAR);rgb=obj.convert('RGB');rgb=ImageEnhance.Color(rgb).enhance(rng.uniform(.72,1.28));rgb=ImageEnhance.Brightness(rgb).enhance(rng.uniform(.75,1.32));rgb.putalpha(obj.getchannel('A'))
    back.alpha_composite(rgb,(round((SIZE-w)/2+rng.uniform(-2,2)),round((SIZE-h)/2+rng.uniform(-2,2))))
    return np.asarray(back.convert('RGB'))


def dataset(keys,views,reps,seed):
    rng=np.random.default_rng(seed);xs=[];ys=[]
    for i,k in enumerate(keys):
        for v in views:
            im=Image.open(ROOT/f'data/private/unit-views/{k}-{v}.png').convert('RGBA');im=im.crop(im.getchannel('A').getbbox())
            for _ in range(reps):xs.append(synth(im,rng));ys.append(i)
    return np.stack(xs),np.array(ys)


def top(model,x):
    with torch.no_grad():return np.concatenate([model(tensor(x[i:i+128])).argsort(1,descending=True).numpy() for i in range(0,len(x),128)])


def real(net,keys):
    manifest=json.loads((ROOT/'data/identity/v1.json').read_text(encoding="utf-8"));rows=[]
    for r in manifest['samples']:
        split=manifest['matches'][r.get('match_key',str(r['part']))]['split'];img=Image.open(ROOT/f"data/private/identity-v1/{split}/{r['sample_id']}.png");ids=top(net,np.asarray(img.convert('RGB').resize((SIZE,SIZE),Image.Resampling.BILINEAR))[None])[0];names=[keys[i] for i in ids];rows.append({'sample':r['sample_id'],'split':split,'view':r['view'],'area':r['area'],'truth':r['hero_id'],'rank':names.index(r['hero_id'])+1 if r['hero_id'] else None,'top5':names[:5]})
    return rows


def run():
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--train',action='store_true');parser.add_argument('--crop',type=Path);args=parser.parse_args();torch.set_num_threads(2);torch.manual_seed(SEED);keys=[x['id'] for x in json.loads((ROOT/'data/roster/s19.json').read_text(encoding="utf-8"))['units']];net=model(len(keys));weights=OUT/'appearance-cpu.npz'
    if args.train:
        x,y=dataset(keys,range(11),9,SEED); val,vy=dataset(keys,[11],4,SEED+1);optim=torch.optim.AdamW(net.parameters(),lr=.002);rng=np.random.default_rng(SEED);lossfn=nn.CrossEntropyLoss();epochs=12
        for epoch in range(epochs):
            net.train();order=rng.permutation(len(y))
            if epoch in (8,10):
                for group in optim.param_groups:group['lr']*=.45
            for i in range(0,len(order),96):
                ids=order[i:i+96];optim.zero_grad();loss=lossfn(net(tensor(x[ids])),torch.from_numpy(y[ids]));loss.backward();optim.step()
            print(f'epoch {epoch+1}/{epochs}',flush=True)
        net.eval();v=top(net,val);np.savez_compressed(weights,**{k:p.numpy() for k,p in net.state_dict().items()},class_ids=np.array(keys));out=dict(seed=SEED,epochs=epochs,train_synthetic=len(y),test_synthetic=len(vy),test_view=11,synthetic_top1=int((v[:,0]==vy).sum()),synthetic_top5=int((v[:,:5]==vy[:,None]).any(axis=1).sum()),synthetic_per_id={k:int((v[vy==i,0]==i).sum()) for i,k in enumerate(keys)},replay=real(net,keys));(OUT/'appearance-audit.json').write_text(json.dumps(out,indent=2)+'\n')
    if args.crop:
        with np.load(weights,allow_pickle=False) as z:
            assert list(z['class_ids'])==keys
            net.load_state_dict({k:torch.from_numpy(z[k]) for k in net.state_dict()})
        net.eval();a=np.asarray(Image.open(args.crop).convert('RGB').resize((SIZE,SIZE),Image.Resampling.BILINEAR))[None];print(json.dumps([keys[i] for i in top(net,a)[0,:5]]))

if __name__=='__main__':run()
