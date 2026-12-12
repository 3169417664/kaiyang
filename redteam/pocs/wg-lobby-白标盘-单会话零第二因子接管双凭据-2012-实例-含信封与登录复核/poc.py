import base64, hashlib, json, time, uuid
import requests
from Crypto.Cipher import AES
requests.packages.urllib3.disable_warnings()
HOST="https://d1unp15hrp7ngf.cloudfront.net"; SITE="2012"; CUR="USDT"
IV=b"5421698523412578"; STATIC="<getSysInfo 下发的 public staticToken>"
def k1(t): return hashlib.md5((t+hashlib.md5(t.encode()).hexdigest()).encode()).hexdigest()[2:18].encode()
def k2(sk,uid): return hashlib.md5((sk+str(uid)).encode()).hexdigest()[:16].encode()
def enc(o,k):
    raw=json.dumps(o,separators=(',',':')).encode(); raw+=b"\x00"*((16-len(raw)%16)%16)
    return base64.b64encode(AES.new(k,AES.MODE_CBC,IV).encrypt(raw)).decode()
def dec(t,k):
    raw=base64.b64decode(t+"="*((4-len(t)%4)%4)); pt=AES.new(k,AES.MODE_CBC,IV).decrypt(raw)
    n=pt[-1]
    if 1<=n<=16 and pt[-n:]==bytes([n])*n: pt=pt[:-n]
    return json.loads(pt.rstrip(b"\x00").decode("utf-8","replace"))
def hdr(sk,uid):
    return {"siteCode":SITE,"currency":CUR,"token":sk,"x-data-mode":"chipher","x-version":"9",
            "platformType":"5","language":"zh-CN","device":str(uuid.uuid4()),"devicetype":"3",
            "x-behavior":"2","x-object-id":json.dumps({"uid":str(uid)}),"Content-Type":"text/plain",
            "User-Agent":"Mozilla/5.0"}
S=requests.Session(); S.trust_env=False
def call(sk,uid,path,body=None):
    key=k2(sk,uid); r=S.post(HOST+path,headers=hdr(sk,uid),data=enc(body or {},key),timeout=25,verify=False)
    time.sleep(1.3); return r.status_code, dec(r.text,key)
def login(user,pwd):
    dto={"username":user,"userpass":pwd,"loginType":1,"os_type":4,"clientType":5,"device":str(uuid.uuid4())}
    r=S.post(HOST+"/hall/api/member/login%0a",headers=hdr(STATIC,0),data=enc(dto,k1(STATIC)),timeout=25,verify=False)
    return r.status_code, dec(r.text,k1(STATIC))
# 1) 只持会话：改登录密码（不提供旧密码）
# call(SK,UID,"/hall/api/member/user/changePass",{"newpass":"Nw2012Zz!7"})
# 2) 新口令真实登录取新会话
# login(USER,"Nw2012Zz!7")  -> data.session_key
# 3) 新会话换提现 pin（省略 secondVerify）
# call(SK2,UID,"/hall/api/member/user/security/modifyWithdrawPass",{"withdrawPass":"246813"})
# call(SK2,UID,"/hall/api/finance/certify/verifyWithdrawalPasswordV2",{"withdrawalPassword":"246813"})  # key
# call(SK2,UID,"/hall/api/finance/certify/verifyWithdrawalPasswordV2",{"withdrawalPassword":"<old>"})   # 423
# 4) 新 pin 授权出金
# call(SK2,UID,"/hall/api/finance/certify/cashV3",{"id":"1","money":"100","isWallet":False,"passwd":"246813","accountType":1,"twoStepVerifyInfo":None,"authVerify":{}})
#    -> "银行卡转账提现未开放" = 已过密码闸；passwd 错 -> 423