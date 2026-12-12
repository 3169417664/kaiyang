#!/usr/bin/env python3
# 免 CF 直连 + mp555 TOTP 登录 + getBetChecked installNo 过滤失效判据
import base64,hmac,random,re,struct,sys,time
import requests,urllib3,ddddocr
urllib3.disable_warnings()
HOST="9299967204-xy8.mm555.co"; BASE="https://216.250.97.6"
UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
ACC,PW="mp555","As123123q1"
MFA="GEZTSMBRG5QTEY3CMUZTIZJSMI4TANJSMRTGIYRXHA4DIMZUMIYQ"
def totp(off=0):
    k=base64.b32decode(MFA+"="*(-len(MFA)%8),casefold=True)
    h=hmac.new(k,struct.pack(">Q",int(time.time()//30)+off),"sha1").digest();o=h[-1]&15
    return str((struct.unpack(">I",h[o:o+4])[0]&0x7fffffff)%10**6).zfill(6)
def sess(sid):
    gw=f"http://hcsu1286798-region-TW-sid-{sid}-t-15:ddf168@us2.cliproxy.io:3010"
    s=requests.Session();s.trust_env=False;s.verify=False
    s.proxies.update({"http":gw,"https":gw})
    s.headers.update({"User-Agent":UA,"Accept-Language":"zh-CN,zh;q=0.9","Host":HOST,
        "Origin":"https://%s"%HOST,"Accept":"application/json, text/javascript, */*; q=0.01"})
    return s
def login(s):
    r=s.get(BASE+"/",timeout=(12,30));b=r.content
    if not(r.status_code==200 and "用户登录".encode() in b): return False   # 或 已被限制 -> 换 sid
    s.get(BASE+"/Member/Login",timeout=(12,30)); ocr=ddddocr.DdddOcr(show_ad=False)
    for _ in range(8):
        rv=s.get(BASE+"/Free/VCode",timeout=(12,30),headers={"Referer":"https://%s/Member/Login"%HOST})
        c=ocr.classification(rv.content) if rv.status_code==200 and len(rv.content)>500 else ""
        if not re.fullmatch(r"[0-9A-Za-z]{4}",c or ""): continue
        r=s.post(BASE+"/Member/AjaxLogin?_=%f"%random.random(),
            data={"account":ACC,"password":PW,"code":c,"mfacode":totp()},timeout=(12,30),
            headers={"Referer":"https://%s/Member/Login"%HOST,"X-Requested-With":"XMLHttpRequest",
                     "Content-Type":"application/x-www-form-urlencoded; charset=UTF-8"})
        print("login",r.status_code,r.text[:120])
        if '"State":1' in r.text: return True
    return False
def ck(s,inst):
    d={"rows":"50","startIndex":"0"}
    if inst is not None: d["installNo"]=inst
    r=s.post(BASE+"/BettingList/getBetChecked",data=d,timeout=(20,60),
        headers={"Referer":"https://%s/BettingList/CheckedBetting"%HOST,
                 "X-Requested-With":"XMLHttpRequest",
                 "Content-Type":"application/x-www-form-urlencoded; charset=UTF-8"})
    return r.status_code,len(r.content),r.text[:80].replace("\n"," ")
if __name__=="__main__":
    s=sess("kb"+str(random.randint(10000,99999)))
    assert login(s),"login fail"
    for inst in ["2026319","9999999","",None]:
        print(inst,ck(s,inst)); time.sleep(2)   # 同长度同批 => installNo 被忽略