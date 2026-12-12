#!/usr/bin/env python3
# 源站 Host 碰撞重定位：目标 vhost 的历史源站全 200/0B 时用它复活
import requests, urllib3, random, string, concurrent.futures as cf
urllib3.disable_warnings()
HOST = "69920297-wuh5.mm555.co"          # 目标 vhost
IPS  = [l.strip() for l in open("i3178/pool_ips.txt") if l.strip()]   # 已知源站池
UA   = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

def rid():
    return "x" + "".join(random.choice(string.ascii_lowercase + string.digits) for _ in range(6))

def one(ip):
    gw = f"http://hcsu1286798-region-TW-sid-{rid()}-t-15:ddf168@us2.cliproxy.io:3010"   # 每发换 sid
    s = requests.Session(); s.trust_env = False; s.verify = False
    s.proxies.update({"http": gw, "https": gw})
    try:
        r = s.get(f"https://{ip}/", timeout=(12, 25), headers={"User-Agent": UA, "Host": HOST})
        return ip, r.status_code, len(r.content)
    except Exception as e:
        return ip, "ERR", type(e).__name__

with cf.ThreadPoolExecutor(10) as ex:
    for ip, st, sz in ex.map(one, IPS):
        if st == 200 and isinstance(sz, int) and sz > 1000:
            print("HIT", ip, st, sz, flush=True)

# 命中后二次确认（必须三条全过才算可用源站）：
# curl -sk -x $TW -H "Host: $HOST" https://$HIT/Member/Login  -> 200/7747 且 grep -c 'BEGIN PUBLIC KEY' = 1
# curl -sk -x $TW -H "Host: $HOST" "https://$HIT/Free/VCode?_=0.1" -> 200/image/Jpeg