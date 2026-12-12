#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""MEXC 扫码登录 /ucenter/api/login/qrcode/{generate,check,binding} 未鉴权实测

结论：
  1) generate 免 cookie / 免验证码 / 无频控，返回 128bit 随机 qrCode（32 位小写 hex，TTL 120s）
  2) check 只凭 qrCode 明文即可被**任意会话**轮询（不校验生成方会话 / deviceId）
  3) binding 未鉴权，任意会话可对他人 qrCode 写入任意 deviceId / requestId（code 0）
  4) 边界：scan/confirm/refresh/cancel/approve/info/state 仍需 ucenter-token → 401

前置：
  pip install curl_cffi        # 必须 chrome131 TLS 指纹，裸 requests 被 Akamai 403
  签名算法（前端）：x-mxc-nonce = 毫秒时间戳
                    canonical = 参数按 key 字典序拼 "k=v&k=v"（form 体则为 body 原文）
                    x-mxc-sign = md5(nonce + canonical + md5(nonce)[7:])
  首次跑建议 --noproxy '*' 或 trust_env=False，避免平台 mitm 代理改写 TLS 指纹造成假阴性。
"""
import hashlib
import json
import random
import time
import uuid

from curl_cffi import requests as creq

BASE = "https://www.mexc.com"
BASE_HDRS = {
    "Origin": "https://www.mexc.com",
    "Referer": "https://www.mexc.com/login",
}


def md5(s: str) -> str:
    return hashlib.md5(s.encode()).hexdigest()


def rand_hex(n: int = 32) -> str:
    return "".join(random.choice("0123456789abcdef") for _ in range(n))


def sign_headers(canonical: str) -> dict:
    nonce = str(int(time.time() * 1000))
    return {
        "x-mxc-nonce": nonce,
        "x-mxc-sign": md5(nonce + canonical + md5(nonce)[7:]),
    }


def generate(sess: creq.Session, device_id: str):
    """canonical 是 query 串形态（按 key 排序），body 却是 JSON —— 别把 JSON 原文去签名。"""
    canonical = f"deviceId={device_id}&timeZoneOffset=-480"
    h = dict(BASE_HDRS)
    h.update(sign_headers(canonical))
    h["Content-Type"] = "application/json"
    r = sess.post(
        f"{BASE}/ucenter/api/login/qrcode/generate",
        data=json.dumps({"deviceId": device_id, "timeZoneOffset": -480}),
        headers=h,
        timeout=20,
    )
    return r


def check(sess: creq.Session, qr: str):
    """form-urlencoded，签的是 body 原文 qrCode=<32hex>。"""
    body = f"qrCode={qr}"
    h = dict(BASE_HDRS)
    h.update(sign_headers(body))
    h["Content-Type"] = "application/x-www-form-urlencoded"
    r = sess.post(
        f"{BASE}/ucenter/api/login/qrcode/check",
        data=body,
        headers=h,
        timeout=20,
    )
    return r


def binding(sess: creq.Session, qr: str, device_id: str, request_id: str):
    """未鉴权写：实测只带 Content-Type: application/json 即返回 code 0。
    若目标版本加了签名，复用 b=f'{"deviceId":"..","qrCode":"..","requestId":".."}' 的 canonical。"""
    payload = {"qrCode": qr, "deviceId": device_id, "requestId": request_id}
    h = dict(BASE_HDRS)
    h["Content-Type"] = "application/json"
    r = sess.post(
        f"{BASE}/ucenter/api/login/qrcode/binding",
        data=json.dumps(payload),
        headers=h,
        timeout=20,
    )
    return r


def main():
    # 会话 A：生成方
    sess_a = creq.Session(impersonate="chrome131", trust_env=False)
    dev_a = rand_hex()
    r = generate(sess_a, dev_a)
    print("[1] generate  A :", r.status_code, r.text[:200])
    qr = json.loads(r.text)["data"]["qrCode"]

    # 会话 B：全新 cookie jar，从未 generate
    sess_b = creq.Session(impersonate="chrome131", trust_env=False)

    r = check(sess_b, qr)
    print("[2] check     B :", r.status_code, r.text[:200], "  <= 期望 code 0 / state NEW")

    r = binding(sess_b, qr, rand_hex(), f"{uuid.uuid4()}.zz123")
    print("[3] binding   B :", r.status_code, r.text[:200], "  <= 期望 code 0")

    # 阴性对照：随机 32hex，服务端应回 12100（证明真的处理并校验 qr 存在）
    bogus = rand_hex()
    r = binding(sess_b, bogus, rand_hex(), f"{uuid.uuid4()}.zz123")
    print("[4] binding bogus:", r.status_code, r.text[:200], "  <= 期望 code 12100")

    r = check(sess_b, bogus)
    print("[5] check bogus :", r.status_code, r.text[:200], "  <= 期望 code 12100")

    # 边界：需登录的环节
    r = sess_b.post(
        f"{BASE}/ucenter/api/login/qrcode/scan",
        data=f"qrCode={qr}",
        headers={
            **BASE_HDRS,
            "Content-Type": "application/x-www-form-urlencoded",
        },
        timeout=20,
    )
    print("[6] scan      B :", r.status_code, r.text[:100], "  <= 期望 401")

    # 频控：无 cookie 连发 generate
    stats = {}
    for _ in range(15):
        code = generate(sess_b, rand_hex()).status_code
        stats[code] = stats.get(code, 0) + 1
        time.sleep(0.4)
    print("[7] generate x15:", stats, "  <= 期望 {200: 15}，无 429/验证码")


if __name__ == "__main__":
    main()