#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
阿里云 SLS (Log Service) v0.6.0 LOG 签名只读核验
用途：验证从 Android APK 静态分析中取得的 AccessKeyId/AccessKeySecret 是否真实有效。
边界：只做 GET /（ListProject）一次只读请求，不做任何写/删/建操作。

判据：
  200 + projects          -> 凭据有效且具备 ListProject 权限
  401 + accessDeniedDetail-> 签名通过、凭据有效，但被 RAM 隐式拒绝（AuthPrincipalType=SubUser / OwnerId / resource ARN）
  400/404 + InvalidAccessKeyId -> 凭据无效或已轮换
"""
import argparse
import base64
import hashlib
import hmac
import sys
import time
from email.utils import formatdate

import requests

EPOCH = time.gmtime()


def sign(sk: str, canonical: str) -> str:
    return base64.b64encode(
        hmac.new(sk.encode(), canonical.encode(), hashlib.sha1).digest()
    ).decode()


def build_auth(ak, sk, date, apiversion="0.6.0", bodyrawsize="0"):
    # CanonicalizedLOGHeaders: 排序后每个 "k:v\n"
    hdrs = {
        "x-log-apiversion": apiversion,
        "x-log-bodyrawsize": bodyrawsize,
        "x-log-signaturemethod": "hmac-sha1",
    }
    canon_headers = "".join(f"{k}:{v}\n" for k, v in sorted(hdrs.items()))
    # VERB \n Content-MD5 \n Content-Type \n Date \n CanonicalizedLOGHeaders CanonicalizedResource
    canonical = f"GET\n\n\n{date}\n{canon_headers}/"
    return hdrs, f"LOG {ak}:{sign(sk, canonical)}"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ak", required=True, help="AccessKeyId（如 LTAI5t...）")
    ap.add_argument("--sk", required=True, help="AccessKeySecret")
    ap.add_argument("--region", default="ap-southeast-1")
    ap.add_argument("--project", default="", help="可选：/ 换成 /<project> 做项目级探测")
    args = ap.parse_args()

    date = formatdate(usegmt=True)  # RFC1123 GMT
    hdrs, auth = build_auth(args.ak, args.sk, date)
    url = f"https://{args.region}.log.aliyuncs.com/"
    headers = dict(hdrs)
    headers["Date"] = date
    headers["Authorization"] = auth

    # 有系统/记录代理时建议 trust_env=False；按需打开
    s = requests.Session()
    s.trust_env = False
    r = s.get(url, headers=headers, timeout=20)

    print("URL         :", url)
    print("HTTP        :", r.status_code)
    print("Content-Type:", r.headers.get("content-type"))
    print("Body        :", r.text[:2000])

    txt = r.text
    if r.status_code == 200:
        print("\n[+] 凭据有效，且 ListProject 有权限")
    elif "InvalidAccessKeyId" in txt:
        print("\n[-] 凭据无效或已轮换（InvalidAccessKeyId）")
    elif "accessDeniedDetail" in txt or '"Unauthorized"' in txt:
        print("\n[+] 签名被服务端认可 ⇒ 凭据真实有效；该 action 被 RAM 隐式拒绝（ImplicitDeny）")
        print("    关注 accessDeniedDetail 中 AuthPrincipalType / AuthPrincipalOwnerId / resource ARN")
    elif "SignatureNotMatch" in txt:
        print("\n[!] 签名不匹配：检查 Date 时效、头是否被代理改写、canonical 串构造")
        sys.exit(2)
    else:
        print("\n[?] 未识别响应，人工判读")


if __name__ == "__main__":
    main()