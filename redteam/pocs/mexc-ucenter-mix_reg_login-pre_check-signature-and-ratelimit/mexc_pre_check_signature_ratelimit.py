#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""MEXC /ucenter/api/mix_reg_login/pre_check 反自动化控制实测
结论：客户端签名头(x-mxc-sign/x-mxc-nonce)未被服务端校验，且无限速/无锁定。

前置：
  pip install curl_cffi            # 必须模拟浏览器 TLS 指纹，裸 requests 会被 Akamai 边缘 403
  本机有系统代理时确认出口正常；平台 mitm 代理会改写 TLS 指纹，建议显式 trust_env/代理策略

判据：
  无签名  -> 200 {"success":true,"code":0,"data":true}
  错签名  -> 200 code=0
  20 连发 -> {200: 20}，无 429 / 555 / 验证码
"""
import hashlib
import time

from curl_cffi import requests as creq

URL = "https://www.mexc.com/ucenter/api/mix_reg_login/pre_check"
BASE_HDRS = {
    "Origin": "https://www.mexc.com",
    "Referer": "https://www.mexc.com/register",
}

sess = creq.Session(impersonate="chrome131")


def pre_check(email, extra_headers=None):
    hdrs = dict(BASE_HDRS)
    hdrs.update(extra_headers or {})
    r = sess.post(URL, data={"email": email}, headers=hdrs, timeout=20)
    return r.status_code, r.text[:160]


def claimed_sign(ts_ms: str, body: str) -> str:
    """前端声称的算法：md5(timestamp + sorted_body + md5(timestamp)[7:])
    仅作对照，服务端并不校验；这里故意可传错误算法。"""
    return hashlib.md5(
        (ts_ms + body + hashlib.md5(ts_ms.encode()).hexdigest()[7:]).encode()
    ).hexdigest()


def main():
    # [1] 完全不带签名头 / 不带 captcha-token
    print("[1] no-sign     :", pre_check("nonexist-probe-778899@example.com"))

    # [2] 故意用错误算法（sha256）伪造签名
    ts = str(int(time.time() * 1000))
    body = "email=a@example.com"
    wrong = hashlib.sha256(
        (ts + body + hashlib.md5(ts.encode()).hexdigest()[7:]).encode()
    ).hexdigest()
    print("[2] wrong-sig   :", pre_check("a@example.com", {
        "x-mxc-sign": wrong,
        "x-mxc-nonce": ts,
    }))

    # [2b] 用声称的正确算法（也是 200，说明验不验都一样）
    print("[2b] claimed-sig:", pre_check("b@example.com", {
        "x-mxc-sign": claimed_sign(ts, "email=b@example.com"),
        "x-mxc-nonce": ts,
    }))

    # [3] 限速探测：0.2s 间隔连发 20 次
    stats = {}
    bodies = set()
    for i in range(20):
        st, bd = pre_check(f"rl-probe-{i}@example.com")
        stats[st] = stats.get(st, 0) + 1
        bodies.add(bd)
        time.sleep(0.2)
    print("[3] ratelimit   :", stats)
    print("    distinct bodies:", len(bodies))
    for b in bodies:
        print("    -", b)


if __name__ == "__main__":
    main()