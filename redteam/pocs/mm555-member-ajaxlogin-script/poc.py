import json,random,re,time,sys,base64,hmac,hashlib,struct
import requests,urllib3,ddddocr
from Crypto.PublicKey import RSA
from Crypto.Cipher import PKCS1_v1_5
urllib3.disable_warnings()
SID,ACC,PWD=sys.argv[1],sys.argv[2],sys.argv[3]; IP=sys.argv[4] if len(sys.argv)>4 else "216.250.97.6"
HOST="9299967204-xy8.mm555.co"
PX=f"http://hcsu1286798-region-TW-sid-{SID}-t-15:ddf168@us2.cliproxy.io:3010"
UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
SEC="GEZTSMBRG5QTEY3CMUZTIZJSMI4TANJSMRTGIYRXHA4DIMZUMIYQ"
def totp():
    k=base64.b32decode(SEC+"="*(-len(SEC)%8));h=hmac.new(k,struct.pack(">Q",int(time.time()//30)),"sha1").digest();o=h[-1]&15
    return str((struct.unpack(">I",h[o:o+4])[0]&0x7fffffff)%10**6).zfill(6)
s=requests.Session();s.trust_env=False;s.verify=False;s.proxies={"http":PX,"https":PX}
s.headers.update({"User-Agent":UA,"Accept-Language":"zh-CN,zh;q=0.9","Host":HOST})
r=s.get(f"https://{IP}/",timeout=(10,30));r.encoding="utf-8"
print("base",r.status_code,len(r.content),("LOGIN" if "用户登录" in r.text else "BAD"),flush=True)
m=re.search(r'id="pubkey"[^>]*>(-----BEGIN PUBLIC KEY-----.*?-----END PUBLIC KEY-----)',r.text,re.S)
key=RSA.import_key(m.group(1).strip()) if m else None
ocr=ddddocr.DdddOcr(show_ad=False)
for i in range(6):
    rv=s.get(f"https://{IP}/Free/VCode",timeout=(10,25),headers={"Referer":f"https://{HOST}/Member/Login"})
    c=ocr.classification(rv.content) if rv.status_code==200 and len(rv.content)>400 else ""
    if not re.fullmatch(r"[0-9A-Za-z]{4}",c or ""): print("ocrbad",repr(c),flush=True);continue
    enc=PWD if not key else base64.b64encode(PKCS1_v1_5.new(key).encrypt(PWD.encode())).decode()
    r=s.post(f"https://{IP}/Member/AjaxLogin?_={random.random()}",data={"account":ACC,"password":enc,"code":c,"mfacode":totp()},
      timeout=(10,30),headers={"Referer":f"https://{HOST}/Member/Login","X-Requested-With":"XMLHttpRequest","Origin":f"https://{HOST}",
      "Content-Type":"application/x-www-form-urlencoded; charset=UTF-8"})
    print(f"try{i} -> {r.status_code}/{len(r.content)} {r.text[:160]}",flush=True)
    if '"State":1' in r.text:
        json.dump({"cookies":s.cookies.get_dict()},open(f"ck_{ACC}.json","w"))
        for p in ["/Home/Index","/Member/Info"]:
            rr=s.get(f"https://{IP}{p}",timeout=(10,30));print("VERIFY",p,rr.status_code,len(rr.content),flush=True)
            open(f"vg_{p.strip('/').replace('/','_')}.html","wb").write(rr.content)
        break
    time.sleep(1.2)