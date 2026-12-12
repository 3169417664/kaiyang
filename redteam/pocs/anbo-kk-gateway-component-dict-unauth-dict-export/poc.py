#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
anbo / KK-Sign-Gateway 后台组件面未授权字典读取
用法:
    python3 kk.py                       # 演示：按 dictCode 取 payment_method
    from kk import call
    call('/api/component/dict/dictType/v1/name/query', {})   # 全量字典 787KB
关键点:
  1) 路径 /api 之后一律用反斜杠，curl 必须 --path-as-is
  2) 必须带全组 TB-* 固定头，否则 10108
  3) body 用紧凑 JSON: json.dumps(body, separators=(',',':'))
"""
import json, hashlib, time, random, string, subprocess

SEC = "vir50sdYjdX48QMR"   # 前端 JS 硬编码 secret
KEY = "K8W4FgBG36"         # 前端 JS 硬编码 key
SITE_ID = "4"
UA = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/139.0.0.0 Safari/537.36")


def headers(body, d):
    nc = ''.join(random.choice(string.ascii_letters + string.digits) for _ in range(16))
    ts = str(int(time.time()))
    bj = json.dumps(body, separators=(',', ':'))
    sg = hashlib.sha1((bj + "|" + nc + "|" + ts + "|" + SEC).encode()).hexdigest()
    h = {
        "Content-Type": "application/json",
        # ---- 浏览器固定头，缺 TB-SITE-ID 等会 10108 ----
        "TB-CLIENT-TYPE": "web_s1",
        "TB-CLIENT-ORIGTYPE": "web",
        "TB-VERSION": "v1.0.1",
        "TB-SITE-ID": SITE_ID,
        "TB-TOKEN": d.get("token", ""),
        "TB-UUID": "u-abcdefghij",
        "SKKTW": "web",
        "QHUJK": "1",
        # ---- 签名头 ----
        "X-KK-APPKEY": KEY,
        "X-KK-NONCE": nc,
        "X-KK-TIMESTAMP": ts,
        "X-KK-SIGN": sg,
        "X-KK-SVN": "3",
        "User-Agent": UA,
    }
    h.update(d.get("extra", {}))
    return h, bj


def call(path, body=None, token="", extra=None, host="www.anbo1760.com", timeout=25):
    """path 用正常正斜杠写 /api/...，函数内部自动把 /api 之后的分隔符换成反斜杠"""
    body = body if body is not None else {}
    d = {"token": token, "extra": extra or {}}
    h, bj = headers(body, d)
    bpath = ("/api" + path[4:].replace('/', '\\')) if path.startswith('/api') else path
    cmd = ["curl", "-sk", "-m", str(timeout), "--path-as-is", "-X", "POST",
           "https://" + host + bpath]
    for k, v in h.items():
        cmd += ["-H", f"{k}: {v}"]
    cmd += ["--data", bj]
    return subprocess.run(cmd, capture_output=True, text=True).stdout


if __name__ == "__main__":
    # 1) 按 dictCode 直取任意后台字典（示例：支付方式）
    print(call('/api/component/dict/dictType/v1/query', {"dictCode": "payment_method"})[:800])
    # 2) 全量导出后台数据字典（约 787KB / 2276 条）
    # print(call('/api/component/dict/dictType/v1/name/query', {}))
    # 3) 批量
    # print(call('/api/component/dict/dictType/v1/batch/query', {"dictCodes": ["payment_method"]}))