#!/usr/bin/env python3
# gptteam.top lookup_pass broker v2: proxy-pool transport + 429 backoff + verified_orders cookie reuse
# deps: cairosvg pillow ddddocr tesseract ; env http(s)_proxy points to rotating pool
import io,re,json,time,ssl,subprocess,os,base64,threading,urllib.request,urllib.error
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from urllib.parse import urlparse,parse_qs
import cairosvg,ddddocr
from PIL import Image
BASE="https://gptteam.top"; UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36"
WORK=os.path.dirname(os.path.abspath(__file__)); STATE=os.path.join(WORK,"broker_state.json"); LOG=os.path.join(WORK,"broker.log")
PORT=int(os.environ.get("PORT","8901")); ctx=ssl.create_default_context(); ctx.check_hostname=False; ctx.verify_mode=ssl.CERT_NONE
ocr=ddddocr.DdddOcr(show_ad=False)
try: ocr.set_ranges("0123456789+-x=?")
except Exception: pass
lock=threading.Lock(); passes={}
def log(o):
    s=json.dumps(o,ensure_ascii=False); open(LOG,"a").write(s+"\n"); print(s[:600],flush=True)
def save(): tmp=STATE+".tmp"; json.dump(passes,open(tmp,"w"),ensure_ascii=False); os.replace(tmp,STATE)
def load():
    global passes
    try: passes=json.load(open(STATE))
    except Exception: passes={}
def http(method,path,cookie=None,data=None,tries=5):
    h={"User-Agent":UA,"Accept":"application/json","Connection":"close"}
    if cookie: h["Cookie"]="session="+cookie
    body=None
    if data is not None: h["Content-Type"]="application/json"; body=json.dumps(data).encode()
    last=(0,{},b"")
    for _ in range(tries):
        req=urllib.request.Request(BASE+path,data=body,headers=h,method=method)
        try:
            r=urllib.request.urlopen(req,timeout=25,context=ctx); return r.status,dict(r.headers),r.read()
        except urllib.error.HTTPError as e:
            b=e.read(); last=(e.code,dict(e.headers),b)
            if e.code==429:
                t=b.decode("utf8","ignore"); m=re.search(r"请\s*(\d+)\s*秒",t); sl=int(m.group(1))+2 if m else 20
                log({"step":"rate_limited","path":path,"sleep":sl}); time.sleep(sl); continue
            return last
        except Exception as e:
            log({"step":"net_error","path":path,"err":str(e)[:100]}); time.sleep(3)
    return last
def payload(ck):
    try: s=ck.split(".")[0]; return json.loads(base64.urlsafe_b64decode(s+"="*(-len(s)%4)))
    except Exception: return {}
def parse(svg):
    png=cairosvg.svg2png(bytestring=svg.encode(),scale=8); img=Image.open(io.BytesIO(png)).convert("RGB")
    p=os.path.join(WORK,"_cap.png"); img.save(p); votes=[]
    try: votes.append(ocr.classification(png))
    except Exception: pass
    for psm in ("7","6","13"):
        r=subprocess.run(["tesseract",p,"stdout","--psm",psm,"-c","tessedit_char_whitelist=0123456789+-xX=?."],capture_output=True,text=True)
        votes.append(r.stdout.replace("\n"," ").strip())
    out=[]
    for v in votes:
        s=v.replace("×","*").replace("x","*").replace("X","*").replace("−","-").replace("—","-").replace("＋","+").replace(" ","")
        for m in re.finditer(r"(\d{1,3})([+\-*])(\d{1,3})",s):
            a,op,b=int(m.group(1)),m.group(2),int(m.group(3)); c=a+b if op=="+" else a-b if op=="-" else a*b
            if c not in out: out.append(c)
    return out,votes
def issue(email,tries=10):
    for _ in range(tries):
        c,h,b=http("GET","/warranty/captcha")
        if c!=200: time.sleep(2); continue
        d=json.loads(b); cands,votes=parse(d["svg"]); log({"step":"captcha","email":email,"votes":votes,"cands":cands})
        for ans in cands[:3]:
            c2,h2,b2=http("POST","/warranty/check",data={"email":email,"code":None,"captcha_token":d["token"],"captcha_answer":str(ans)})
            t=b2.decode("utf8","ignore"); log({"step":"check","email":email,"ans":ans,"http":c2,"body":t[:150]})
            if c2==200:
                m=re.search(r"session=([^;]+)",h2.get("Set-Cookie","")); return (m.group(1) if m else ""),json.loads(b2),ans
            if c2 in (400,403): break
        time.sleep(1)
    return None,None,None
def ensure(email,force=False):
    with lock:
        cur=passes.get(email)
        if cur and not force and payload(cur["cookie"]).get("lookup_pass",{}).get("until",0)-time.time()>180: return cur
        ck,chk,ans=issue(email)
        if not ck: return {"email":email,"error":"captcha_failed"}
        rec={"email":email,"cookie":ck,"payload":payload(ck),"issued_at":int(time.time()),"captcha_answer":ans,"check":chk}
        passes[email]=rec; save(); log({"step":"issue","email":email,"until":rec["payload"].get("lookup_pass",{}).get("until")}); return rec
def call(email,method,path,body=None):
    rec=ensure(email)
    if "cookie" not in rec: return rec
    c,h,b=http(method,path,cookie=rec["cookie"],data=body)
    m=re.search(r"session=([^;]+)",h.get("Set-Cookie",""))
    if m: rec["cookie"]=m.group(1); rec["payload"]=payload(m.group(1)); save()
    try: js=json.loads(b)
    except Exception: js=b.decode("utf8","ignore")[:2000]
    return {"email":email,"path":path,"target_http":c,"body":js}
class H(BaseHTTPRequestHandler):
    def send(self,code,obj):
        b=json.dumps(obj,ensure_ascii=False).encode(); self.send_response(code)
        self.send_header("Content-Type","application/json; charset=utf-8"); self.send_header("Content-Length",str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self):
        u=urlparse(self.path); q={k:v[0] for k,v in parse_qs(u.query).items()}
        if u.path=="/health": return self.send(200,{"ok":True,"cached":list(passes.keys()),"ts":int(time.time())})
        if u.path=="/pass": return self.send(200,ensure(q.get("email","")))
        if u.path=="/query": return self.send(200,call(q.get("email",""),"GET",q.get("path","/shop/my-orders?email="+q.get("email",""))))
        if u.path=="/verify": return self.send(200,call(q.get("email",""),"POST","/shop/orders/verify",{"order_id":int(q.get("order_id","0")),"proof":q.get("proof","")}))
        return self.send(404,{"error":"not found"})
    def do_POST(self):
        u=urlparse(self.path); q={k:v[0] for k,v in parse_qs(u.query).items()}
        n=int(self.headers.get("Content-Length") or 0); raw=self.rfile.read(n) if n else b""
        if u.path=="/proxy": return self.send(200,call(q.get("email",""),q.get("method","GET"),q.get("path","/"),json.loads(raw) if raw else None))
        return self.send(404,{"error":"not found"})
    def log_message(self,*a): pass
if __name__=="__main__":
    load(); ThreadingHTTPServer(("127.0.0.1",PORT),H).serve_forever()