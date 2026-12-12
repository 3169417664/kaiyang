import os,json,base64,gzip,zlib,sys,hashlib,time,random
from playwright.sync_api import sync_playwright
HOST="gtnsfxnv-hf332com.xyz"; PORT=6524
UA=<REDACTED>("ARTEX_UA")
def dec(t):
    t=t.strip().strip('"')
    for _ in range(2):
        try:
            raw=base64.b64decode(t+"="*((4-len(t)%4)%4))
            try: t=gzip.decompress(raw).decode('utf-8','ignore')
            except: t=zlib.decompress(raw,-15).decode('utf-8','ignore')
        except: break
    return t
LN,PW=<REDACTED>[1],<REDACTED>[2]
def md5(s): return hashlib.md5(s.encode()).hexdigest()
def wi(k): return k.replace("2","B").replace("7","G")
with sync_playwright() as p:
    b=p.chromium.launch(headless=True,args=["--no-sandbox","--ignore-certificate-errors"])
    ctx=b.new_context(user_agent=UA,ignore_https_errors=True,viewport={"width":1280,"height":900})
    pg=ctx.new_page(); resp={}
    def onresp(r):
        if "/tools/_ajax/" in r.url:
            act=r.url.split("/tools/_ajax/")[-1].split("?")[0]; resp[act]=(r.status,r.text())
    pg.on("response",onresp)
    pg.goto(f"https://{HOST}:{PORT}/login",timeout=30000,wait_until="domcontentloaded"); pg.wait_for_timeout(1800)
    pg.evaluate("""(a)=>{let inp=[...document.querySelectorAll('input')];let ts=inp.filter(i=>i.type==='text'||i.type==='');let ps=inp.filter(i=>i.type==='password');function s(e,v){e.value=v;e.dispatchEvent(new Event('input',{bubbles:true}));e.dispatchEvent(new Event('change',{bubbles:true}));}if(ts[0])s(ts[0],a.l);if(ps[0])s(ps[0],a.p);}""",{"l":LN,"p":PW})
    btn=pg.evaluate("""()=>{let e=[...document.querySelectorAll('button,div,span,a,input[type=button]')].find(x=>{let t=(x.innerText||x.value||'').trim();return t==='登 录'||t==='登录'});if(e){let r=e.getBoundingClientRect();return {x:r.x+r.width/2,y:r.y+r.height/2}}return null}""")
    pg.mouse.click(btn["x"],btn["y"]); pg.wait_for_timeout(4000)
    print("LOGIN:",dec(resp.get("login",(0,""))[1])[:200])
    def call(action, req):
        k=str(int(time.time()*1000))+str(int(random.random()*1e15))
        body=dict(req); body["encryKey"]=k; body["encryValue"]=md5(HOST+"/tools/_ajax/"+action+wi(k))
        js="""async (args)=>{let r=await fetch('/tools/_ajax/'+args.action,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(args.body),credentials:'include'});return [r.status,await r.text()];}"""
        st,t=pg.evaluate(js,{"action":action,"body":body}); return st,dec(t)
    for a,req in [("getUserBanlance",{}),("getUserBanlance",{"loginName":"zx12345"}),("userCardBoxInfo",{"accountId":439523792})]:
        print(a,req,"->",call(a,req))
    b.close()