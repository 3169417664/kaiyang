#!/usr/bin/env python3
# WG-lobby 系 bffApi 批量网关客户端
# 信封：AES-128-CBC，key = md5(token + md5hex(token))[2:18]，IV = b"5421698523412578"，ZeroPadding，base64
# 用途：把直连被 trial 门禁拒绝的子路由以子请求形式交给网关派发
import base64, hashlib, json, ssl, sys, time, urllib.request

TOKEN = "<GUEST_TOKEN>"          # 匿名访客可从目标前端取得
BASE  = "https://<API_HOST>"     # 例：前端 config_data.json 中的 api_domain
SITE  = "<SITE>"                 # token 所属站点域名（domain / webauthndomain）
SC    = "<SITECODE>"
IV    = b"5421698523412578"
UA    = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36"


def key_for(token):
    md5 = hashlib.md5(token.encode()).hexdigest()
    return hashlib.md5((token + md5).encode()).hexdigest()[2:18].encode()


def enc(obj, token=TOKEN):
    from Crypto.Cipher import AES
    pt = json.dumps(obj, separators=(",", ":")).encode()
    if len(pt) % 16:
        pt += b"\x00" * (16 - len(pt) % 16)          # ZeroPadding
    ct = AES.new(key_for(token), AES.MODE_CBC, IV).encrypt(pt)
    return base64.b64encode(ct).decode()


def dec(b64, token=TOKEN):
    from Crypto.Cipher import AES
    pt = AES.new(key_for(token), AES.MODE_CBC, IV).decrypt(base64.b64decode(b64.strip()))
    return pt.rstrip(b"\x00").decode("utf-8", "replace")


def call(routes, scene="homeFirstLoad", token=TOKEN):
    """routes = [(route, params), ...]，route 形如 /api/member/user/vip（不带 /hall 前缀）"""
    req_id = "9a8b7c6d-1111-4222-8333-%012d" % int(time.time())
    subs = [{"id": "sub-req-%d" % (i + 1), "route": r, "params": p or {}, "header": None}
            for i, (r, p) in enumerate(routes)]
    body = {"scene": scene, "requestId": req_id, "header": None, "data": subs}
    data = enc(body, token).encode()
    hdrs = {
        "accept": "application/json, text/plain, */*",
        "content-type": "text/plain",
        "origin": "https://" + SITE,
        "referer": "https://" + SITE + "/",
        "user-agent": UA,
        "accept-language": "en",
        "appsystem": "unknown",
        "appversion": "v7.6.53",
        "browsertype": "Chrome v157.0.0.0",
        "clienttimezone": "+8",
        "currency": "USDT",
        "device": "00000000-0000-0000-0000-000000000000",
        "devicebrand": "unknown",
        "devicemodel": "Chrome v157.0.0.0",
        "domain": SITE,
        "language": "en",
        "operatingsystem": "Linux",
        "physicaldevicemodel": "unknown",
        "platformtype": "5",
        "sitecode": SC,
        "timestamp": str(int(time.time())),
        "token": token,
        "webauthndomain": SITE,
        "x-custom-referer": "https://" + SITE + "/",
        "x-data-mode": "chipher",                     # 必须 chipher，plain 部分接口不受理
        "x-device": "1-1",
        "x-object-id": json.dumps({"uid": "", "browserLanguage": "en-US", "init": {
            "device": "", "created": int(time.time() * 1000), "version": 1794043575000}},
            separators=(",", ":")),
        "x-request-id": req_id,
        "x-version": "7.6.53",
    }
    req = urllib.request.Request(BASE + "/hall/api/gohal/bffApi", data=data, headers=hdrs, method="POST")
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}),
                                         urllib.request.HTTPSHandler(context=ctx))
    with opener.open(req, timeout=30) as resp:
        raw = resp.read().decode()
        status = resp.getcode()
    return status, dec(raw, token)


def direct(route):
    """阴性对照：直连子路由，应看到 trial 拒绝码 -2"""
    req = urllib.request.Request(BASE + "/hall" + route, headers={
        "token": TOKEN, "sitecode": SC, "currency": "USDT",
        "language": "en", "platformtype": "5", "domain": SITE,
        "user-agent": UA,
    })
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}),
                                         urllib.request.HTTPSHandler(context=ctx))
    with opener.open(req, timeout=30) as resp:
        return resp.getcode(), resp.read().decode()


if __name__ == "__main__":
    routes = json.load(open(sys.argv[1]))
    # 1) 对照
    r0 = routes[0]["route"]
    print("[direct]", r0, direct(r0)[1][:200])
    # 2) 网关派发
    st, out = call([(r["route"], r.get("params", {})) for r in routes],
                   scene=sys.argv[2] if len(sys.argv) > 2 else "homeFirstLoad")
    print("HTTP", st)
    try:
        obj = json.loads(out)
        print(json.dumps(obj, ensure_ascii=False, indent=1))
        for item in (obj.get("data", {}) or {}).get("data", []):
            print("[sub]", item.get("route"), "code=", item.get("code"),
                  "result=", json.dumps(item.get("result"), ensure_ascii=False)[:300])
    except Exception:
        print(out)
