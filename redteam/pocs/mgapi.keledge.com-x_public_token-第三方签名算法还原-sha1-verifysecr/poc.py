# mgapi.keledge.com X_Public_Token 第三方签名算法（VerifyAppId=65）

## 算法
Token = SHA1( sorted_concat + VerifySecret )
- sorted_concat：对所有请求参数（除 X_Public_Token 本身）构造 `key.toLowerCase()/key=value`，按该串字典序排序，去掉 `/` 前缀段，得到 `key=value`（key 保留原始大小写，value 原样），无分隔符 join
- 空值参数（X_Public_DeviceToken= 等）【保留】参与签名
- 盐 = VerifySecret = `OI2W_Y12w%2H98ad1xae1`（来自 /Organization/Detail 匿名泄露，VerifyAppId=65）
- 哈希 = SHA1，输出十六进制大写

## 参与签名字段（SSRF 回连实测）
X_Public_ApiVersion=1.0, X_Public_AppVersion=1.0.0, X_Public_AppId, X_Public_DeviceToken, X_Public_Nonce(uuid), X_Public_TimeStamp(yyyy-MM-dd HH:mm:ss), account, password

## Python 复算
```python
import hashlib
def sign(params, secret="OI2W_Y12w%2H98ad1xae1"):
    parts = [f"{k.lower()}/{k}={v}" for k, v in params.items()]
    parts.sort()
    concat = "".join(p.split("/", 1)[1] for p in parts)
    return hashlib.sha1((concat + secret).encode()).hexdigest().upper()
```

## 证据样本
- Nonce=7c473574b6d14cfb97d82c8500aa720d / 15:17:46 / account=15196615488 → Token=5DD8165234865109DADEC215093D2F12405F348B
- Nonce=84fa3c8b07044c1e813d061c345f95a7 / 15:17:49 → Token=4618D84DC8B521342CA0B88899687F25C47AE71C
- Nonce=913424e9dc5b4e7f99beccc9885b24d3 / 16:00:40 / AppId 空 → Token=449C807E06DD04419C2CF96093C64059BF32617D

## 注意
ProviderImport 控制器（/ProviderImport/*）的「需要token」(Code14) 是独立第三方令牌校验，X_Public_Token 签名本身未直接解锁该端点，token 字段名/位置待定位。