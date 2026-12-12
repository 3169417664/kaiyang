登录 payload（前端 84294 chunk handleLogin）：
{account: username, password: RSA_encrypt(md5(password)), code: null, captchaKey: null, googleCode: null}
RSA 公钥硬编码于 chunk 模块 61317（2048-bit, MIGf...IDAQAB），JSEncrypt 默认 PKCS#1 v1.5 padding；md5 为 js-md5 0.7.3（模块 83386）。
python 关键代码：
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import padding
import hashlib, base64
key=serialization.load_pem_public_key(PEM)
ct=key.encrypt(hashlib.md5(pw.encode()).hexdigest().encode(), padding.PKCS1v15())
password=base64.b64encode(ct).decode()
对照判据：未加密体→HTTP400「数据无法解密」；正确加密体→HTTP200「用户名或密码错误!」（进入账号校验分支）。