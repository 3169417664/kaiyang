#!/usr/bin/env python3
# 复算 Ok-Verify 三头（GET 版），实测 10 个不同只读端点 14 发零失败
import hashlib, hmac, base64, uuid, time

def key_of(token, ts_ms):
    h = hashlib.sha256(token.encode()).hexdigest()
    sec = ts_ms // 1000
    f = (sec // 600) % 32
    d = (sec // 3600) % 32
    return ''.join(h[(f + (d + p) * p) % 32] for p in range(32))

def sig_of(k, m):
    return base64.b64encode(hmac.new(k.encode(), m.encode(), hashlib.sha256).digest()).decode()

def sign_get(pathname, query=""):
    """GET: msg = url.replace('?','') = pathname + query"""
    tok = str(uuid.uuid4()); ts = int(time.time() * 1000)
    msg = pathname + query
    return {"Ok-Verify-Token": tok, "Ok-Timestamp": str(ts),
            "Ok-Verify-Sign": sig_of(key_of(tok, ts), msg)}, msg