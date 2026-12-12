#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""LyLme Spage admin_token 离线伪造器 v2 —— 修正版
源码级核对(admin/login.php L268/L279 + include/member.php L35, v2.7.0 与 master 一致):
  stored = md5('lylme' + 明文)          # DB 中 admin_pwd（单层拼接，无内层md5！）
  sid    = md5(user + stored)           # cookie 中第二段
  token  = authcode(user + "\\t" + sid, 'ENCODE', SYS_KEY='lylme_key')
!!! 旧版 kb2205/lylme_token.py 的 sid=md5(user+明文) 是错的，用它爆破必然全部无效 !!!
另注意 urllib 默认自动跟随 302 会把 login.php 页当 200 造成假阳性，必须用 NoRedirect handler。
"""
import hashlib, base64, time, sys

SYS_KEY = "lylme_key"

def md5(s):
    return hashlib.md5(s.encode("utf-8", "surrogateescape")).hexdigest() if isinstance(s, str) else hashlib.md5(s).hexdigest()

def _rc4_like(data_bytes, cryptkey):
    key_length = len(cryptkey)
    box = list(range(256))
    rndkey = [ord(cryptkey[i % key_length]) for i in range(256)]
    j = 0
    for i in range(256):
        j = (j + box[i] + rndkey[i]) % 256
        box[i], box[j] = box[j], box[i]
    out = bytearray()
    a = j = 0
    for ch in data_bytes:
        a = (a + 1) % 256
        j = (j + box[a]) % 256
        box[a], box[j] = box[j], box[a]
        out.append(ch ^ (box[(box[a] + box[j]) % 256]))
    return bytes(out)

def authcode_encode(string, key=SYS_KEY, expiry=0):
    key_md5 = md5(key)
    keya = md5(key_md5[:16])
    keyb = md5(key_md5[16:32])
    keyc = md5(str(time.time() * 1000))[-4:]
    cryptkey = keya + md5(keya + keyc)
    plain = ("%010d" % (expiry + int(time.time()) if expiry else 0)) + md5(string + keyb)[:16] + string
    enc = _rc4_like(plain.encode("latin-1", "ignore"), cryptkey)
    b64 = base64.b64encode(enc).decode()
    return keyc + b64.replace("=", "")

def stored_hash(plain):
    return md5("lylme" + plain)

def make_token(user, plain):
    sid = md5(user + stored_hash(plain))
    return authcode_encode("%s\t%s" % (user, sid), SYS_KEY)