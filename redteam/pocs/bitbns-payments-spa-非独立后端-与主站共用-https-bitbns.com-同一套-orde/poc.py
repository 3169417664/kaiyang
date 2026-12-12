#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
bitbns payments SPA 三态矩阵探针（负面结论复现用）
结论：payments 非独立后端；零 cookie / +xsrf-token / +app_call 三态逐字节同形。
"""
import os, time, requests

BASE = "https://bitbns.com"
UA = os.environ.get("ARTEX_UA") or ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
      "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36")
GET_EPS = ["getBalance", "getLockedBalance", "getMyDepositLimits",
           "getUserName", "isLoggedIn", "fetchUPIUser"]
POST_EPS = ["getPremiumDepositStatus", "getSubmittedDetails", "getStatus",
            "isBankAvailable"]


def sess():
    s = requests.Session(); s.trust_env = False; s.proxies = {}
    s.headers.update({"User-Agent": UA, "Accept": "application/json, text/plain, */*",
                      "Origin": BASE, "Referer": BASE + "/payments"})
    return s


def hit(s, m, p, hdr=None, data=None, ck=None):
    h = dict(hdr or {})
    if m == "POST":
        h.setdefault("Content-Type", "application/x-www-form-urlencoded")
    time.sleep(1.4)
    r = s.request(m, BASE + p, headers=h, data=data, cookies=ck,
                  timeout=25, allow_redirects=False)
    return r.text


s = sess()
for tag, hdr in [("A_zero_cookie", {}), ("B_xsrf_header", {"xsrf-token": s.cookies.get("XSRF-TOKEN") or "x"}),
                 ("C_app_call", {"app_call": "1"})]:
    print("=" * 20, tag)
    for e in GET_EPS:
        print("  GET  %-24s %s" % (e, hit(s, "GET", "/order/%s/" % e, hdr)[:110]))
    for e in POST_EPS:
        print("  POST %-24s %s" % (e, hit(s, "POST", "/order/%s/" % e, hdr, data="")[:110]))
# 预期：三态同形；零 cookie 均无业务数据