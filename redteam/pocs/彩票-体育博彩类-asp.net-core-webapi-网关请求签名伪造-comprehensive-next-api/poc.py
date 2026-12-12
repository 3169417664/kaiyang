import hmac,hashlib,base64,json,uuid,time,urllib.parse,subprocess

def b64u(b): return base64.urlsafe_b64encode(b).decode().rstrip('=')
def sha256(d): return hashlib.sha256(d).digest()
def canon(o):
    if isinstance(o,list): return [canon(x) for x in o]
    if isinstance(o,dict):
        return {k:canon(o[k]) for k in sorted(o.keys()) if o[k] is not None}
    return o
def qcanon(qs):
    pairs=urllib.parse.parse_qsl(qs,keep_blank_values=True) if qs else []
    pairs.sort(key=lambda kv:(kv[0],kv[1]))
    return urllib.parse.urlencode(pairs)
def sign(method,path,query,body,auth=None,ts=None,nonce=None):
    ts=ts or str(int(time.time()*1000)); nonce=nonce or str(uuid.uuid4())
    mh=b64u(sha256(json.dumps(canon({"method":method.upper(),"path":path,"query":query}),separators=(',',':')).encode()))
    bh=b64u(sha256(json.dumps(canon(body),separators=(',',':')).encode()))
    msg=f"TS={ts}\nnonce={nonce}\nmessageHash={mh}\nbodyHash={bh}"
    key=sha256(("comprehensive-next-api-request:"+(auth or "guest")).encode())
    sig=b64u(hmac.new(key,msg.encode(),hashlib.sha256).digest())
    return {"X-Request-Sign":"1","x-ts":ts,"x-nonce":nonce,"x-signature":sig}

GW="https://583-api1.doeuqa.vip"
SITE="https://llq6fa.45640399.cc"
UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36"
def call(method,path,body=None,auth=None,extra=None):
    hdrs=sign(method,path,"",body,auth)
    cmd=["curl","-sk","--max-time","25","-D","-","-o","/tmp/bb2","-X",method,GW+path,
         "-H","User-Agent: "+UA,"-H","Accept: application/json, text/plain, */*",
         "-H","Origin: "+SITE,"-H","Referer: "+SITE+"/"]
    for k,v in hdrs.items(): cmd+=["-H",f"{k}: {v}"]
    for k,v in (extra or {}).items(): cmd+=["-H",f"{k}: {v}"]
    if body is not None: cmd+=["-H","Content-Type: application/json","--data",json.dumps(body)]
    p=subprocess.run(cmd,capture_output=True,text=True,encoding='utf-8',errors='ignore')
    b=open('/tmp/bb2',encoding='utf-8',errors='ignore').read()
    return p.stdout,b

if __name__=="__main__":
    print(call("POST","/api/Rec/Initialize/GetInitializeUrlVH",{"h5Type":1}))