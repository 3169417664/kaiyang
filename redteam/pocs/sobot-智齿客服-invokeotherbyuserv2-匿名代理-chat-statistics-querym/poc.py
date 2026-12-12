import hmac,hashlib,time,json,requests
KEY="sobot*&^%$#@!"; SYS="<companyId>"; BASE="https://sg.sobot.com"
UID="<visitor uid>"  # = md5(sysNum+email) 或 init/v7 返回
def tv(v):
    if v is None: return "null"
    if isinstance(v,bool): return "true" if v else "false"
    if isinstance(v,(str,int,float)): return str(v)
    return "{"+",".join(json.dumps(k)+":"+tv(v[k]) for k in sorted(v))+"}"
def sign(path,p):
    ts=int(time.time()*1000); o=dict(p); o['timestamp']=ts
    s=hmac.new(KEY.encode(),(path+"".join(tv(o[k]) for k in sorted(o))).encode(),hashlib.sha256).hexdigest()
    o['visitorSign']=s; return o
# cid 列举
r=requests.post(BASE+"/chat-web/user/v2/queryUserCids",data=sign("/chat-web/user/v2/queryUserCids",{"uid":UID,"time":0}),timeout=30)
print(r.text)
cid=r.json()["cids"][0]
# 经代理取会话正文
p={"uid":UID,"url":"chat-statistics/sessionRecordMsg/queryMsg","method":"get",
   "param":json.dumps({"cid":cid},separators=(',',':')),"fromUrl":"","pageUrl":"https://www.yubit.com/","tag":""}
r=requests.get(BASE+"/chat-web/data/invokeOtherByUserV2.action",params=sign("/chat-web/data/invokeOtherByUserV2.action",p),timeout=30)
print(r.status_code,len(r.text)); print(r.text[:800])