"""Regenerate anonymized move features from the local reviewed clip / exact-frame review sheets."""
import argparse, io, json, subprocess
from pathlib import Path
from PIL import Image
from .replay_move_vision import observe


def export(media,out):
    spec=json.loads(Path('data/position/visual-sources.json').read_text());outdata={}
    for stem,s in spec.items():
        frames={};source=media/s['file'];sheet=None if 'clip_origin_ms' in s else Image.open(source)
        for i,t in enumerate(s['times_ms']):
            if sheet is None:
                cmd=['ffmpeg','-v','error','-ss',f"{(t-s['clip_origin_ms'])/1000:.3f}",'-i',str(source),'-frames:v','1','-f','image2pipe','-c:v','png','-']
                im=Image.open(io.BytesIO(subprocess.check_output(cmd)))
            else:
                w,h=s['tile'];c=s['columns'];x=i%c*w;y=i//c*h
                if sheet.width!=c*w or sheet.height<y+h:raise ValueError(f'invalid sheet: {source}')
                im=sheet.crop((x,y,x+w,y+h))
            frames[str(t)]=observe(im,s['origin_xy'])
        outdata[stem]=frames
    out.write_text(json.dumps(outdata,separators=(',',':'))+'\n')

if __name__=='__main__':
    cli=argparse.ArgumentParser();cli.add_argument('--media',type=Path,required=True);cli.add_argument('--out',type=Path,required=True);a=cli.parse_args();export(a.media,a.out)
