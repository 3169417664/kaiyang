# param 构造（python 等价）
import hashlib,base64,urllib.parse,time
from Crypto.Cipher import AES
def pkcs7(b,n=16): return b+b'\x00'*(0) if False else b+bytes([n-len(b)%n])*(n-len(b)%n)
def make_url(addr, agent, deskey, md5key, cmd, fields:dict):
    p = "s=%d&" % cmd + "&".join(f"{k}={v}" for k,v in fields.items())
    ct = AES.new(deskey.encode(), AES.MODE_ECB).encrypt(pkcs7(p.encode()))
    param = urllib.parse.quote(base64.b64encode(ct).decode(), safe='')
    ts = int(time.time()*1000)
    key = hashlib.md5(f"{agent}{ts}{md5key}".encode()).hexdigest()
    return f"{addr}?agent={agent}&timestamp={ts}&param={param}&key={key}"

# 只读验活（goal 9 口径）：cmd=3 查分，account 需为真实玩家账号才回数据
# make_url("https://<host>:<port>/channelHandle","<agent>","<desKey>","<md5Key>",3,{"account":"<player>"})

# 已知密钥集（均出自公开可读桶的演示代码，端点均已下线/白名单）
# cg5.co:  agent=API075  des=8PuMl5mVAEg1tve7 md5=PAPHa94wCR94iNOw  (php/java)
#          agent=127063  des=AbCb33g881hsL666 md5=88A7E7FE14U018SY  (go)
# ky206:   agent=30089  des=8b19c070be984f0a md5=3fb134453b8b49eb linecode=lc30089
# 样例：    agent=10066  des(cipher only)=c42e60b1d28a45f2  md5Key=90ad30d5286d451a(推断)