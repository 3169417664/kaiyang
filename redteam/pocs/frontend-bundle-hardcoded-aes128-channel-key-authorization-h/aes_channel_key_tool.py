#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
前端 bundle 硬编码 AES 通道密钥 —— 提取 / 离线加解密 / 构造 Authorization 头

场景：资金/支付/交易所类 SPA（Vite/webpack）把 defaultKey / defaultIV / encryptFields 写死在前端 JS，
      用来加密 Authorization 头（AES-ECB(token + "||" + epoch)）以及 password / newPassword /
      oldPassword / confirmPassword / pin / securityCode 等字段。密钥随 JS 公开下发 ⇒ 任何访客
      都能离线解密，或按同样格式构造请求。

前置：目标静态资源匿名可访问（无需账号）；本机 pip install pycryptodome。

用法：
  python3 aes_channel_key_tool.py https://<target>/static/js/request-<hash>.js
  python3 aes_channel_key_tool.py --key <KEY> --dec <hex>
  python3 aes_channel_key_tool.py --key <KEY> --enc '{"password":"123456"}'
  python3 aes_channel_key_tool.py --key <KEY> --auth '<token>'

注意：
  * IV 字面量可能不是 16 字节（实测某站 defaultIV 为 17 字符），AES-CBC 只吃前 16 字节，必须截断；
  * Authorization 头用的是 ECB（不带 IV）；字段加密走 CBC 还是 ECB，必须以 bundle 里 encrypt()
    的实现为准 —— 本工具只在 ECB 路径上做过实测；
  * 只 GET 公开静态文件。构造出的头除非在授权范围内，不要实际提交给上游业务 API。
"""

import argparse
import re
import sys
import time
import urllib.request

from Crypto.Cipher import AES
from Crypto.Util.Padding import pad, unpad

UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36"


def fetch_js(url: str) -> str:
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=20) as r:
        return r.read().decode("utf-8", "replace")


def extract(js: str):
    """从 bundle 里抠出 defaultKey / defaultIV / encryptFields。"""
    def one(pat):
        m = re.search(pat, js)
        return m.group(1) if m else None

    key = one(r"""defaultKey\s*[:=]\s*["']([^"']+)["']""")
    iv = one(r"""defaultIV\s*[:=]\s*["']([^"']+)["']""")
    m = re.search(r"""encryptFields\s*[:=]\s*\[([^\]]*)\]""", js)
    fields = re.findall(r"""["']([A-Za-z0-9_]+)["']""", m.group(1)) if m else []
    return key, iv, fields


def enc_ecb(key: bytes, plaintext: bytes) -> str:
    return AES.new(key, AES.MODE_ECB).encrypt(pad(plaintext, 16)).hex()


def dec_ecb(key: bytes, cipher_hex: str) -> bytes:
    return unpad(AES.new(key, AES.MODE_ECB).decrypt(bytes.fromhex(cipher_hex)), 16)


def enc_cbc(key: bytes, iv: str, plaintext: bytes) -> str:
    ivb = iv.encode()[:16]            # CryptoJS 对超长 IV 只用到前 16 字节
    return AES.new(key, AES.MODE_CBC, ivb).encrypt(pad(plaintext, 16)).hex()


def dec_cbc(key: bytes, iv: str, cipher_hex: str) -> bytes:
    ivb = iv.encode()[:16]
    return unpad(AES.new(key, AES.MODE_CBC, ivb).decrypt(bytes.fromhex(cipher_hex)), 16)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("url", nargs="?", help="前端 JS 的 URL，自动提取常量")
    ap.add_argument("--key")
    ap.add_argument("--iv", default="")
    ap.add_argument("--enc")
    ap.add_argument("--dec")
    ap.add_argument("--cbc", action="store_true", help="加解密走 CBC（需 --iv）")
    ap.add_argument("--auth", help="token：生成 Authorization: Bearer <AES-ECB(token||epoch)>")
    a = ap.parse_args()

    key, iv = a.key, a.iv
    if a.url:
        js = fetch_js(a.url)
        k2, iv2, fields = extract(js)
        print(f"[+] bundle {len(js)} bytes")
        print(f"[+] defaultKey   = {k2}")
        print(f"[+] defaultIV    = {iv2!r}  (len={len(iv2) if iv2 else 0})")
        print(f"[+] encryptFields= {fields}")
        for kw in ("AES", "encrypt(", "decrypt(", "ECB", "CBC", "Authorization"):
            print(f"    hit {kw!r}: {js.count(kw)}")
        key, iv = key or k2, iv or (iv2 or "")

    if not key:
        sys.exit("[-] 没拿到 key：手工在 bundle 里 grep defaultKey / AES.encrypt / newKey")

    kb = key.encode()
    if len(kb) not in (16, 24, 32):
        sys.exit(f"[-] key 长度 {len(kb)} 不是 16/24/32，多半取错了变量")

    if a.dec:
        out = dec_cbc(kb, iv, a.dec) if a.cbc else dec_ecb(kb, a.dec)
        print(out.decode("utf-8", "replace"))
    if a.enc:
        ct = enc_cbc(kb, iv, a.enc.encode()) if a.cbc else enc_ecb(kb, a.enc.encode())
        print(ct)
    if a.auth:
        ts = int(time.time())
        ct = enc_ecb(kb, f"{a.auth}||{ts}".encode())
        print(f"Authorization: Bearer {ct}")
        print(f"# 明文: {a.auth}||{ts}")


if __name__ == "__main__":
    main()

# ---------------------------------------------------------------------------
# 原始验证命令（逐字保留，目标实测时用的就是这两条）
#
# 1) 字段加密（AES-128-ECB/PKCS7）：
# python3 -c "from Crypto.Cipher import AES; from Crypto.Util.Padding import pad,unpad; k=b'IcvU7dZJSOmHiKBW'; c=AES.new(k,AES.MODE_ECB).encrypt(pad(b'{\"password\":\"123456\"}',16)); print(c.hex(), unpad(AES.new(k,AES.MODE_ECB).decrypt(c),16))"
#   → 15b71e0afcc6d15f10759ab59afbe84194f98735b70d912a174a25334c7cd8a7 b'{\"password\":\"123456\"}'
#
# 2) Authorization 头（token + "||" + epoch）：
# python3 -c "from Crypto.Cipher import AES; from Crypto.Util.Padding import pad,unpad; k=b'IcvU7dZJSOmHiKBW'; p=b'<token>||1759999999'; c=AES.new(k,AES.MODE_ECB).encrypt(pad(p,16)); print('Bearer '+c.hex()); print(unpad(AES.new(k,AES.MODE_ECB).decrypt(c),16))"
#   → Bearer 9eef6fd44ee24c85419af48cc9918c94e3fe6b7a2ca71e8ad353864ce5ed8d31 / b'<token>||1759999999'
#
# 本例目标常量（换目标必须重新从前端 bundle 提取，不同站不同 key）：
#   defaultKey    = IcvU7dZJSOmHiKBW   (16B，AES-128)
#   defaultIV     = wxycdn2024initvec  (17 字符，CBC 只用前 16 → wxycdn2024initve)
#   encryptFields = ["password","newPassword","oldPassword","confirmPassword","pin","securityCode"]
# ---------------------------------------------------------------------------
