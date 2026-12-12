import base64,hashlib,json,requests
from Crypto.Cipher import AES
IV=b"5421698523412578"; STATIC="<公开 staticToken>"
K1=hashlib.md5((STATIC+hashlib.md5(STATIC.encode()).hexdigest()).encode()).hexdigest()[2:18]
def enc(o,k):
    d=json.dumps(o,ensure_ascii=False).encode(); p=16-len(d)%16; d+=bytes([p])*p
    return base64.b64encode(AES.new(k.encode(),AES.MODE_CBC,IV).encrypt(d)).decode()
def dec(b,k):
    raw=base64.b64decode(b+"="*((4-len(b)%4)%4)); pt=AES.new(k.encode(),AES.MODE_CBC,IV).decrypt(raw)
    pt=pt[:-pt[-1]] if 0<pt[-1]<=16 else pt; return pt.decode('utf-8','replace')
H="https://<api-host>"; SC="<siteCode>"; CUR="CNY"
h={"siteCode":SC,"currency":CUR,"token":STATIC,"x-version":"9","x-data-mode":"chipher","Content-Type":"text/plain"}
r=requests.get(H+"/hall/api/finance/payTypeV4?osType=4",headers=h,verify=False,timeout=20)
print(dec(r.text,K1))  # sign_key
r=requests.post(H+"/hall/api/finance/pay/NOPayList",headers=h,data=enc({},K1),verify=False,timeout=20)
print(dec(r.text,K1))  # 全量真实通道 + paycenter url
# pback 定标：time 必须取 GET /getServerTime?t=1 的秒级值