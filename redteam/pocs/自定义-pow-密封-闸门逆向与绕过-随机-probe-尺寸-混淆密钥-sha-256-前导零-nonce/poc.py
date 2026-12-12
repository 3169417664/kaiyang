import re,hashlib,json,subprocess,os,time,base64
H="jerry-ccs.im"; IP="4.240.102.37"; UA=os.environ["ARTEX_UA"]
def curl(args,jar=None):
    base=["curl","-sk","--max-time","30","--resolve",f"{H}:443:{IP}"]
    if jar: base+=["-b",jar,"-c",jar]
    return subprocess.run(base+args,capture_output=True,text=True)
def cycle(jar="s.jar"):
    if os.path.exists(jar): os.remove(jar)
    curl(["-o","p.html","-w","%{http_code}","-H",f"User-Agent: {UA}","-H","Accept: text/html","-H",f"Referer: https://{H}/auth/","-H",f"Origin: https://{H}",f"https://{H}/auth/?_={int(time.time()*1000)}"],jar)
    p=open("p.html",encoding="utf-8",errors="replace").read()
    W,Hh=map(int,re.search(r'jc_layout_probe[^>]*width:(\d+)px;height:(\d+)px',p).groups())
    b=re.search(r'bootstrap\?s=auth&(?:amp;)?b=([a-f0-9.]+)',p).group(1)
    curl(["-o","b.js","-H",f"User-Agent: {UA}","-H",f"Referer: https://{H}/auth/",f"https://{H}/api/sec/bootstrap?s=auth&b={b}"],jar)
    js=open("b.js").read()
    arr=lambda n:[int(x) for x in re.search(n+r'\s*=\s*\[([^\]]+)\]',js).group(1).split(',')]
    v=lambda n:int(re.search(n+r'\s*=\s*(\d+)',js).group(1))
    k=''.join(''.join(chr(((x-v(f'_a{i}'))^v(f'_m{i}'))&0xff) for x in arr(f'_c{i}')) for i in range(4))
    cid=re.search(r'_cid\s*=\s*"([^"]+)"',js).group(1); diff=int(re.search(r'_diff\s*=\s*(\d+)',js).group(1))
    n=0
    while True:
        d=hashlib.sha256((f"{cid}|{k}|{W}x{Hh}|1:"+str(n)).encode()).digest(); lz=0
        for bt in d:
            if bt==0: lz+=8
            else: lz+=8-bt.bit_length(); break
        if lz>=diff: break
        n+=1
    curl(["-o","v.json","-H",f"User-Agent: {UA}","-H","Content-Type: application/json","-H",f"Referer: https://{H}/auth/","-H",f"Origin: https://{H}","--data",json.dumps({"source":"auth","cid":cid,"nonce":n,"w":W,"h":Hh,"env":1,"elapsed":2000}),f"https://{H}/api/sec/verify"],jar)
    d=json.loads(open("v.json").read())
    assert d.get("ok"), d
    open("captcha.png","wb").write(base64.b64decode(d["b64"]))
    return d  # d["seal"], d["csrf"], d["nonce"]
# 表单提交：csrfmiddlewaretoken=d["csrf"]&cf-turnstile-response=&_jc_seal=d["seal"]
#           &_jc_telemetry={"e":14,"k":9,"p":6,"d":5200}&website_url=&login=..&password=..&captcha=<OCR>&captcha_nonce=d["nonce"]