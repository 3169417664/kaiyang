import hashlib, time, uuid as uuidlib, urllib.parse, subprocess, sys
SECRET="24e90401fcb002ae2d8793d612fdcaf86"; CID="h5client"; BASE="https://scrm.itcast.cn"
def forge(params):
    ps={k:v for k,v in params.items() if k!="sig" and v is not None}
    s="&".join(f"{k}={ps[k]}" for k in sorted(ps))
    return hashlib.md5((s+"&"+SECRET).encode()).hexdigest()
def call(path, extra=None, timeout=15):
    ts=str(int(time.time()*1000)); u=str(uuidlib.uuid4())
    body={"cid":CID,"ts":ts,"uuid":u}
    if extra: body.update(extra)
    body["sig"]=forge(body)
    data=urllib.parse.urlencode(body)
    cmd=["curl","-sk","--noproxy","*","--connect-timeout","12","-m",str(timeout),"-X","POST",BASE+path,
         "-H","Content-Type: application/x-www-form-urlencoded",
         "-H","User-Agent: Mozilla/5.0 (Linux; Android 12) AppleWebKit/537.36","--data",data]
    p=subprocess.run(cmd,capture_output=True,text=True)
    return p.stdout
# 用法: python forge.py /api/open/refund/bank/list "bank=工商" "province=北京市" "city=北京市" "key=" "page=1"