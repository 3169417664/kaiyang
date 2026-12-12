import numpy as np
from PIL import Image, ImageDraw, ImageFont
from collections import deque
FONTS = [f"ttfs/{i}.ttf" for i in range(1, 7)]   # 取自目标 public/static/fonts/ttfs/
DIGITS = "123456789"
ANGLES = range(-42, 43, 2)
def mask_of(path):
    a = np.asarray(Image.open(path).convert("RGB")).astype(np.int16)
    return ((a[:,:,0] < 151) & (a[:,:,1] < 151) & (a[:,:,2] < 151))
def components(m, minpx=20):
    H, W = m.shape; seen = np.zeros_like(m, bool); out = []
    for y in range(H):
        for x in range(W):
            if m[y,x] and not seen[y,x]:
                q = deque([(y,x)]); seen[y,x] = True; px = []
                while q:
                    cy, cx = q.popleft(); px.append((cy,cx))
                    for dy in (-1,0,1):
                        for dx in (-1,0,1):
                            ny, nx = cy+dy, cx+dx
                            if 0<=ny<H and 0<=nx<W and m[ny,nx] and not seen[ny,nx]:
                                seen[ny,nx]=True; q.append((ny,nx))
                ys=[p[0] for p in px]; xs=[p[1] for p in px]
                if len(px) >= minpx:
                    out.append(dict(y0=min(ys),y1=max(ys),x0=min(xs),x1=max(xs),n=len(px)))
    out.sort(key=lambda d: d["x0"]); return out
_tc = {}
def tmask(fi, d, ang):
    k=(fi,d,ang)
    if k in _tc: return _tc[k]
    f = ImageFont.truetype(FONTS[fi], 22)
    c = Image.new("L", (80,80), 0)
    ImageDraw.Draw(c).text((35,35), d, fill=255, font=f, anchor="ls")
    if ang: c = c.rotate(ang, resample=Image.BICUBIC, center=(35,35), expand=False)
    b = np.asarray(c) > 110; ys,xs = np.where(b)
    if len(ys)==0: return None
    t = b[ys.min():ys.max()+1, xs.min():xs.max()+1]; _tc[k]=t; return t
def norm_h(binimg, H=40):
    h,w = binimg.shape; nw=max(1,int(round(w*H/h)))
    a = np.asarray(Image.fromarray((binimg*255).astype(np.uint8)).resize((nw,H), Image.BILINEAR)) > 110
    out = np.zeros((H,H), bool)
    if nw <= H: out[:, (H-nw)//2:(H-nw)//2+a.shape[1]] = a
    else: s=(nw-H)//2; out[:, :] = a[:, s:s+H]
    return out
def score(patch, t):
    a=norm_h(patch); b=norm_h(t); best=0
    for dy in (-1,0,1):
        for dx in (-1,0,1):
            bb=np.roll(np.roll(b,dy,0),dx,1); i=(a&bb).sum(); u=(a|bb).sum()
            best=max(best, i/u if u else 0)
    return best
def solve_png(path):
    m = mask_of(path)
    comps = [c for c in components(m) if (c["y1"]-c["y0"])>=8 and (c["x1"]-c["x0"])>=2]
    if len(comps) != 4: return None   # 粘连则丢弃该帧，换下一帧
    res = []
    for c in comps:
        patch = m[c["y0"]:c["y1"]+1, c["x0"]:c["x1"]+1]
        best=(0,None,None)
        for fi in range(6):
            for d in DIGITS:
                for ang in ANGLES:
                    t=tmask(fi,d,ang)
                    if t is None: continue
                    s=score(patch,t)
                    if s>best[0]: best=(s,d,fi)
        res.append(best)
    return "".join(r[1] for r in res), res   # 多帧共识：取 3 帧结果一致者
