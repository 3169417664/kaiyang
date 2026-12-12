# basekx GA 自助绑定（无再认证）验证脚本骨架
import base64, hashlib, hmac, struct, time, json, urllib.parse, requests
BASE='https://www.basekx.com'
H={'platform':'web','version':'3.1.2','lang':'zh-CN','tenantId':'1','Authorization':'<JWT>','User-Agent':'<ARTEX_UA>'}
s=requests.Session(); s.trust_env=False
def totp(secret, t=None, period=30, digits=6):
    if t is None: t=int(time.time())
    key=base64.b32decode(secret.upper())
    c=int(t)//period
    h=hmac.new(key, struct.pack('>Q', c), hashlib.sha1).digest()
    o=h[19]&15
    return str((struct.unpack('>I',h[o:o+4])[0]&0x7fffffff)%10**digits).zfill(6)
r=s.get(BASE+'/uc/u/google?cb=%08x'%int.from_bytes(__import__('os').urandom(4),'big'), headers=H, timeout=20)
secret=json.loads(r.text)['data'].split('secret=')[1].split('&')[0]
code=totp(secret)
r=s.post(BASE+'/uc/u/user/security/google', headers=H, data={'googleCode':code}, timeout=20)
print('bind:', r.text)   # {"code":0,"msg":"success","data":null}
print('infos:', s.get(BASE+'/uc/u/user/infos', headers=H, timeout=20).text)  # googleSecurityStatus:1
# 门槛解除验证（无副作用，测后删除）
r=s.post(BASE+'/uc/u/apiUser/add', headers=H, data={'name':'probeapi','ips':'','asset':'false','deal':'false','withdraw':'false','googleCode':totp(secret)}, timeout=20)
print('apikey:', r.text)