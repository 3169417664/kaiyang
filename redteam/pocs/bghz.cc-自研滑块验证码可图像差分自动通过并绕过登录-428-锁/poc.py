#!/usr/bin/env python3
# 自动求解 /api/captcha/slider 并过 verify：对 bg PNG 按列求相邻行 RGB 差分，取差分能量前15列均值/2 得缺口x
# 返回 {captchaId, token} 可直接放进 /api/auth/login 的 captchaId/captchaCode 字段
import json, base64, io, urllib.request, time
from PIL import Image
B = "https://www.bghz.cc"
def get(p):
    for i in range(5):
        try: return json.load(urllib.request.urlopen(urllib.request.Request(B+p, headers={"User-Agent":"Mozilla/5.0"}),timeout=20))
        except Exception: time.sleep(8)
def post(p,o):
    r=urllib.request.Request(B+p,data=json.dumps(o).encode(),headers={"User-Agent":"Mozilla/5.0","Content-Type":"application/json"})
    for i in range(4):
        try: return json.load(urllib.request.urlopen(r,timeout=20))
        except urllib.error.HTTPError as e: return {"http":e.code}
        except Exception: time.sleep(8)
def solve():
    for att in range(10):
        d=get("/api/captcha/slider")
        if not d: continue
        d=d["data"]
        bg=base64.b64decode(d["bg"].split(",")[1])
        im=Image.open(io.BytesIO(bg)).convert("RGBA"); w,h=im.size; px=im.load()
        y0,y1=d["y"]*2,min((d["y"]+56)*2,h-1)
        edges=[]
        for x in range(2,w-2):
            s=sum(abs(px[x,y][0]-px[x,y+1][0])+abs(px[x,y][1]-px[x,y+1][1])+abs(px[x,y][2]-px[x,y+1][2]) for y in range(y0,y1))
            edges.append((s,x))
        edges.sort(reverse=True)
        cols=sorted(x for s,x in edges[:15])
        cx=sum(cols)//len(cols)//2
        r=post("/api/captcha/slider/verify",{"captchaId":d["captchaId"],"x":cx,"y":d["y"]})
        if r and r.get("code")==200: return d["captchaId"], r["data"]["token"]
        time.sleep(4)
cid,tok=solve()
print(cid,tok)
# 登录：post("/api/auth/login",{"userName":u,"password":p,"captchaId":cid,"captchaCode":tok})