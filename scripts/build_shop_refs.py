"""Build compact reference descriptors from the pinned Riot manifest, not recordings."""
import hashlib,io,json,time,urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from PIL import Image
from m2_visual_features import vector

D=Path("data/roster")
def fetch(url):
    for i in range(3):
        try:
            with urllib.request.urlopen(url,timeout=30) as f:return f.read()
        except OSError:
            if i==2:raise
            time.sleep(i+1)

def main():
    roster=json.loads((D/"s19.json").read_text());raw=fetch(roster["source"])
    assert hashlib.sha256(raw).hexdigest()==roster["source_sha256"]
    data=json.loads(raw)["data"]
    def one(u):
        item=data[u["id"]];filename=item["image"]["full"]
        url=f"https://ddragon.leagueoflegends.com/cdn/{roster['version']}/img/tft-champion/{filename}"
        blob=fetch(url);im=Image.open(io.BytesIO(blob)).convert("RGB");w,h=im.size
        # Card UI overlays mostly the left edge; include the full art and a
        # fixed inner crop approximating the existing video measurement ROI.
        boxes={"full":(0,0,w,h),"inner":(round(.055*w),round(.04*h),round(.93*w),round(.93*h))}
        return dict(id=u["id"],source=url,sha256=hashlib.sha256(blob).hexdigest(),size=im.size,
                    features={k:{f"{a}x{b}":vector(im,box,(a,b)) for a,b in [(4,3),(8,6)]} for k,box in boxes.items()})
    with ThreadPoolExecutor(8) as pool:refs=list(pool.map(one,roster["units"]))
    (D/"shop-art-references.json").write_text(json.dumps(refs,separators=(',',':'))+'\n')
if __name__=="__main__":main()
