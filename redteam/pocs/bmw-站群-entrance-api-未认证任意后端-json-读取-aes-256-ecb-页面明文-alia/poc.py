import base64,hashlib,requests,urllib3,random,time,json,sys
from Crypto.Cipher import AES
urllib3.disable_warnings()
ALIAS="Ym13OTk5"                      # 从页面 var alias = '...' 取
KEY=hashlib.md5(ALIAS.encode()).hexdigest().encode()
GW="http://user-region-HK-sid-{sid}-t-15:pw@proxy:3010"   # 或直连
IP,HOSTH="8.216.58.205","bmw9899.com"
def pad(b):
    n=16-len(b)%16; return b+bytes([n])*n
def enc(o):
    return base64.b64encode(base64.b64encode(AES.new(KEY,AES.MODE_ECB).encrypt(pad(json.dumps(o,separators=(",",":")).encode())))).decode()
def dec(t):
    return AES.new(KEY,AES.MODE_ECB).decrypt(base64.b64decode(base64.b64decode(t))).rstrip(b"\x10").decode("utf-8","replace")
def call(url):
    sid="q%d%d"%(int(time.time()*1000)%1000000,random.randint(10,99))
    px={"http":GW.format(sid=sid),"https":GW.format(sid=sid)}
    r=requests.post(f"https://{IP}/entrance/api",timeout=(10,25),proxies=px,verify=False,
        headers={"User-Agent":"Mozilla/5.0","Host":HOSTH,"Content-Type":"application/x-www-form-urlencoded",
                 "Referer":f"https://{HOSTH}/web/","X-Requested-With":"XMLHttpRequest"},
        data={"requestData":enc({"url":url,"params":"[]"})})
    print(url,r.status_code,len(r.content)); 
    try: print(dec(r.text.strip())[:1500])
    except Exception: print(r.text[:200])
for u in sys.argv[1:]: call(u); time.sleep(1.0)