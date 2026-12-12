# 可知平台(keledge) 分片 PDF 解密配方（实测通过）

前置：commonauthorize 返回 Data.Key(344 字符 base64=256 字节) 与 221 个 SplitFileUrls。

1) 取同次 rsa/create 的私钥：POST /transfer/rsa/create (AppId=63, kezhi_h5, 盐 jfdxxx6P(^ds*)afdd*) 返回 PublicKeyPemStr+PrivateKeyPemStr（每次调用生成新 keypair，必须用与 devicekey 同一次的公钥对应的私钥）。
2) RSA 解密 Key：
```python
from Crypto.PublicKey import RSA
from Crypto.Cipher import PKCS1_v1_5
key_enc = base64.b64decode(Data['Key'])   # 256 bytes
rsa = RSA.import_key(PrivateKeyPemStr)
aes_key = PKCS1_v1_5.new(rsa).decrypt(key_enc, None)  # 16 bytes = AES-128 密钥
```
3) 下载分片：SplitFileUrls[i] 用 curl -L（302 到 renyou.keledge.com:50002/transfer/dcd/net/content/stream?q=...&fn=...），返回 AES 加密分片。
4) 解密分片：
```python
from Crypto.Cipher import AES
from Crypto.Util.Padding import unpad
pt = unpad(AES.new(aes_key, AES.MODE_ECB).decrypt(blob), 16)  # 结果以 %PDF 开头
```
关键点：Key 是 PKCS#1 v1.5（非 OAEP）；AES 是 AES-128-ECB + PKCS7（非 AES-256/CBC）。