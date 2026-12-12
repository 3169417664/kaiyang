#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""HitPoints PHP SDK 示例硬编码开发者 app_key 的三态验活（只读）

判据（api.hitpoints.com）：
  403101 developer app id is currently disabled -> app_key 真实注册、当前禁用
  401100 invalid app id.[<APPID>]              -> app_key 不存在
  401104 missing appid                         -> 未带 APPID 头（自检）
  401102 Ban: current IP ... is blocked        -> 错误 APPID 试太多，出口 IP 被封

用法：
  python3 hitpoints_sdk_devapp_key_oracle.py --repo ./seagm_hitpoints-php-sdk
  python3 hitpoints_sdk_devapp_key_oracle.py --app-key <KEY> --app-secret <SECRET>
"""
import argparse, base64, hashlib, hmac, http.client, re, ssl, sys, time, uuid
from pathlib import Path

HOST = "api.hitpoints.com"
PATH = "/v1/items"

def make_sign(params: dict, date_gmt: str, secret: str) -> str:
    # ApiTrait::convertToString：关联数组 ksort 后按值拼接（不含 key）
    raw = "".join(str(params[k]) for k in sorted(params))
    return base64.b64encode(
        hmac.new(secret.encode(), (raw + date_gmt).encode(), hashlib.sha256).digest()
    ).decode()

def probe(app_id: str, secret: str, timeout=20) -> tuple:
    params = {"currency": "MYR", "random_key": str(uuid.uuid4())}
    date_gmt = time.strftime("%a, %d %b %Y %H:%M:%S GMT", time.gmtime())
    sign = make_sign(params, date_gmt, secret)
    qs = "&".join(f"{k}={v}" for k, v in params.items())
    ctx = ssl.create_default_context()  # 目标证书正常时无需关闭校验
    conn = http.client.HTTPSConnection(HOST, 443, timeout=timeout, context=ctx)
    try:
        conn.request("GET", f"{PATH}?{qs}", headers={
            "Content-Type": "application/x-www-form-urlencoded",
            "APPID": app_id,
            "Date-GMT": date_gmt,
            "Sign": sign,
        })
        r = conn.getresponse()
        return r.status, r.read(600).decode("utf-8", "replace")
    finally:
        conn.close()

def extract_pairs(repo: Path):
    pairs = []
    for f in sorted((repo / "examples").glob("*.php")):
        t = f.read_text(errors="replace")
        k = re.search(r"'app_key'\s*=>\s*'([^']+)'", t)
        s = re.search(r"'app_secret'\s*=>\s*'([^']+)'", t)
        if k and s:
            pairs.append((f.name, k.group(1), s.group(1)))
    # 按 key 去重
    seen, uniq = set(), []
    for name, k, s in pairs:
        if k not in seen:
            seen.add(k); uniq.append((name, k, s))
    return uniq

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", help="已 clone 的 seagm_hitpoints-php-sdk 目录")
    ap.add_argument("--app-key"); ap.add_argument("--app-secret")
    ap.add_argument("--control-after", type=int, default=3,
                    help="真 key 测完后等几秒再做随机 APPID 对照（避免连发触发 IP 封禁）")
    a = ap.parse_args()

    targets = []
    if a.repo:
        targets = extract_pairs(Path(a.repo))
        if not targets:
            sys.exit("[-] examples/ 下没找到 app_key/app_secret")
    elif a.app_key and a.app_secret:
        targets = [("<cli>", a.app_key, a.app_secret)]
    else:
        sys.exit("需要 --repo 或 --app-key/--app-secret")

    for fname, k, s in targets:
        print(f"[*] {fname}  APPID={k}")
        try:
            st, body = probe(k, s)
            print(f"    HTTP {st} {body}")
        except Exception as e:
            print(f"    [!] {type(e).__name__}: {e}（代理/TLS 失败多为假阴性，改直连重试）")
        time.sleep(3.5)

    # 阴性对照：随机 APPID。注意——错 APPID 反复试会被 401102 封出口 IP，放在最后且只打一次
    time.sleep(a.control_after)
    print("[*] control APPID=ARTXRANDOMAPPID000000000")
    try:
        st, body = probe("ARTXRANDOMAPPID000000000", targets[0][2])
        print(f"    HTTP {st} {body}")
    except Exception as e:
        print(f"    [!] {type(e).__name__}: {e}")

if __name__ == "__main__":
    main()
