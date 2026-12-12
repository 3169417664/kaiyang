# TOTP 动态截断修正（实战）

错误（KB#39557 旧写法）：
```python
digest = hmac.new(key, struct.pack(">Q", counter), hashlib.sha1).digest()
# 错：固定取 16:20
code = "%06d" % ((struct.unpack(">I", digest[16:20])[0] & 0x7fffffff) % 1000000)
```

正确（RFC 6238 / RFC 4226）：
```python
digest = hmac.new(key, struct.pack(">Q", counter), hashlib.sha1).digest()
off = digest[-1] & 0x0f
code = str((struct.unpack(">I", digest[off:off+4])[0] & 0x7fffffff) % 10**6).zfill(6)
```

自检（RFC 6238 SHA1 向量）：
- secret base32 `GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ`（ASCII "12345678901234567890"）
- counter=0 → 755224
- counter=1 → 287082

实测：修正前对 34.92.225.127:8891 的 admin + 明文 google_secret 做 -300s..+300s 全窗口扫描，全部 4009（验证码错误）；修正后当前窗口一次即 code=200，取得 authorization。结论：**全窗口 4009 不是时钟问题，先检查截断算法或种子是否对应正确账号/库**。