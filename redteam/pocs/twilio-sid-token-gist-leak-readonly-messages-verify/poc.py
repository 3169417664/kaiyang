#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Twilio 凭据只读验活（发现于公开 gist 硬编码的场景）

用法：
    pip install requests
    python twilio_cred_check.py --sid AC<32hex> --token <auth_token>
    # 或
    export TWILIO_SID=AC<32hex>
    export TWILIO_TOKEN=<auth_token>
    python twilio_cred_check.py

判据：
    200 + JSON 带 "messages" 数组  -> 凭据有效（Auth Token 未轮换）
    401 / 404                       -> 凭据失效，结论不成立

安全：全程只发 GET，不会发送短信、不修改任何资源。
"""
import argparse
import json
import os
import sys

import requests

API = "https://api.twilio.com/2010-04-01/Accounts/{sid}/Messages.json"
ACCOUNT = "https://api.twilio.com/2010-04-01/Accounts/{sid}.json"

FIELDS = ("sid", "from", "to", "date_sent", "status", "body")


def mask_phone(s):
    """PII 打码：+17187047511 -> +1718***7511"""
    if not isinstance(s, str) or len(s) < 6:
        return s
    return s[:5] + "***" + s[-4:]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sid", default=os.getenv("TWILIO_SID"))
    ap.add_argument("--token", default=os.getenv("TWILIO_TOKEN"))
    ap.add_argument("--page-size", type=int, default=1,
                    help="只读探测建议 1；取样本可到 50")
    ap.add_argument("--show-body", action="store_true",
                    help="打印 body 原文（默认打码长度提示）")
    a = ap.parse_args()

    if not a.sid or not a.token:
        sys.exit("need --sid/--token or env TWILIO_SID/TWILIO_TOKEN")
    if not a.sid.startswith("AC"):
        print("[!] 注意：Account SID 以 AC 开头；SK 开头的是 API Key SID，"
              "路径仍须用所属 Account SID")

    s = requests.Session()
    s.trust_env = False          # 不继承本机代理/TUN，避免 fake-IP 或 407
    auth = (a.sid, a.token)

    # 0) 账号元信息（一次，用于归属判断）
    try:
        ra = s.get(ACCOUNT.format(sid=a.sid), auth=auth, timeout=20)
        print("[account] HTTP", ra.status_code)
        if ra.status_code == 200:
            d = ra.json()
            print("  friendly_name:", d.get("friendly_name"))
            print("  status/type  :", d.get("status"), "/", d.get("type"))
    except Exception as e:
        print("[account] error:", e)

    # 1) 只读拉一条 Messages
    r = s.get(API.format(sid=a.sid), auth=auth,
              params={"PageSize": a.page_size}, timeout=20)
    print("[messages] HTTP", r.status_code, len(r.content), "B")

    if r.status_code == 200:
        d = r.json()
        print("  account_sid:", d.get("account_sid"))
        msgs = d.get("messages", [])
        print("  messages   :", len(msgs))
        for m in msgs:
            row = {k: m.get(k) for k in FIELDS}
            row["from"] = mask_phone(row.get("from"))
            row["to"] = mask_phone(row.get("to"))
            if row.get("body") and not a.show_body:
                row["body"] = str(row["body"])[:24] + "...(%d chars)" % len(str(row["body"]))
            print(" ", json.dumps(row, ensure_ascii=False))
        print("[+] VERDICT: 凭据有效（token 未轮换）")
        return 0

    print("  raw:", r.text[:500])
    print("[-] VERDICT: 凭据无效/已轮换（401 Authentication Error 或 404）")
    return 1


if __name__ == "__main__":
    sys.exit(main())