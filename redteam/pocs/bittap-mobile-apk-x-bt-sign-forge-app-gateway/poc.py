#!/usr/bin/env python3
# BitTap 移动端网关 X-BT-SIGN 离线复算 / 三态对照
# 用法：
#   export BT_M_APIKEY='<APK libapp.so 内 bta 前缀移动端 APIKEY>'
#   export BT_M_SIGNKEY='<APK libapp.so 内 16 位 HMAC 密钥>'
#   python3 bittap_mobile_sign_forge.py
#   python3 bittap_mobile_sign_forge.py --host https://app2.bittap.com --path /asset/app/v1/configCoinChains
# 依赖：仅标准库。密钥与 apikey 属硬编码凭据，按脱敏规则不落库原值，用时从 APK 现取。
import hashlib, hmac, os, random, ssl, string, sys, time
import urllib.error, urllib.request

HOST = "https://app.bittap.com"
APIKEY = os.environ.get("BT_M_APIKEY", "")
KEY = os.environ.get("BT_M_SIGNKEY", "").encode()
UA = "okhttp/4.9.0"

ctx = ssl.create_default_context()
ctx.check_hostname = False
ctx.verify_mode = ssl.CERT_NONE


def canon(ts, nonce, params=None):
    """移动端 canonical 串：排序后的 query 参数 + &timestamp=<ms>&nonce=<16位>。
    无 query 参数时仍以 '&' 开头：&timestamp=..&nonce=.. （少这个 & 会 410003）"""
    s = "&".join(f"{k}={v}" for k, v in sorted((params or {}).items()))
    return (s + "&" if s else "&") + f"timestamp={ts}&nonce={nonce}"


def headers(sig_key=None, sign=True):
    ts = str(int(time.time() * 1000))            # 13 位毫秒
    nonce = "".join(random.choice(string.ascii_letters + string.digits) for _ in range(16))
    h = {
        "User-Agent": UA,
        "Client-Type": "app",                     # 移动端必须 app
        "Accept": "application/json",
    }
    if APIKEY:
        h["X-BT-APIKEY"] = APIKEY
    if sign:
        h["X-BT-TS"] = ts
        h["X-BT-NONCE"] = nonce
        h["X-BT-SIGN"] = hmac.new(sig_key or KEY, canon(ts, nonce).encode(),
                                  hashlib.sha256).hexdigest()
    return h


def go(path, hdrs, method="GET", body=None):
    req = urllib.request.Request(HOST + path, headers=hdrs, method=method,
                                 data=body.encode() if body else None)
    # 有本地代理时务必绕开，否则会碰到 TLS EOF / 代理页
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}),
                                         urllib.request.HTTPSHandler(context=ctx))
    try:
        with opener.open(req, timeout=20) as r:
            return r.status, r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace")
    except Exception as e:
        return "ERR", str(e)


def show(tag, res, n=400):
    print(f"\n### {tag}\nSTATUS {res[0]}\n{(res[1] or '')[:n]}")


def main():
    global HOST
    if "--host" in sys.argv:
        HOST = sys.argv[sys.argv.index("--host") + 1]
    path = "/ucenter/app/v1/user/info"
    if "--path" in sys.argv:
        path = sys.argv[sys.argv.index("--path") + 1]
    if not APIKEY or not KEY:
        sys.exit("请先 export BT_M_APIKEY / BT_M_SIGNKEY（从 APK libapp.so strings 现取）")

    # A 阴性对照：完全不带 X-BT-* → 期望 410002 invalid.api.key
    show("A unsigned", go(path, {"User-Agent": UA}))
    # B APIKEY 合法但签名用错密钥 → 期望 410003 invalid.signature（证明 APIKEY 有效，仅密钥不符）
    show("B wrong sign key", go(path, headers(sig_key=b"me0ucj68m3epyliq")))
    # C 正解 → 期望 401 system.unauthorized（签名层已放行，落到下游会话鉴权）
    h = headers()
    show("C correct sign, no Authorization", go(path, h))
    # D 同一套头换前缀/换主机复用 → 仍 401 说明签名不绑 path/host
    show("D same headers -> /asset/app/v1/configCoinChains",
         go("/asset/app/v1/configCoinChains", h))
    print("\n判据：A=410002 invalid.api.key / B=410003 invalid.signature / "
          "C=401 system.unauthorized（签名层已绕过，注意仍需会话，不要宣称已取到数据）")


if __name__ == "__main__":
    main()