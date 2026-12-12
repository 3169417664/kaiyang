# 现象
official.*-t1t1.cyou（Nuxt 3 SSR）所有 API 响应体为带引号的 base64 字符串（如 `"isWc305Y50hY..."`），实为 base64(nonce12 | ciphertext | tag16) 的 AES-256-GCM 静态加密。密钥 32 字节字面量内嵌于公开 chunk **/nuxt/DsG_mrf5.js**：

- 密钥（hex）：`aa2ff4b85078b48e02f1b33c65dd04f19dcfc686a935e81ba03634dec1db0c33`
- JS 中形态：`const y=Uint8Array.from([170,47,244,184,80,120,180,142,2,241,179,60,101,221,4,241,157,207,198,134,169,53,232,27,160,54,52,222,193,219,12,51])` + `crypto.subtle.importKey("raw",a,{name:"AES-GCM"}).decrypt(...)` 的解密器 `p(t,o)`
- 双域（mdyadw / utketu）该 chunk md5=`aa2337b37201c68557a914f13707e130` 逐字节一致 → 全域名池共享静态密钥

# 复现步骤
前置：公网可达 official.*-t1t1.cyou；python3 + pycryptodome；无需任何账号。

1) 确认密文形态（匿名）：
```
curl -s "https://official.mdyadw-t1t1.cyou/api/userinfo" -A "Mozilla/5.0"
→ "isWc305Y50hYcSficECFe6Z0Ve3E5GPnWSYXUW7hqfUQWyQNveFNiRM3jae8OweJmhhtHFp7nP/oWJuhChqHw97C0ZYbKD8"
```

2) 取密钥 chunk：
```
curl -s "https://official.mdyadw-t1t1.cyou/nuxt/DsG_mrf5.js" -o DsG_mrf5.js
grep -o "Uint8Array.from(\[[0-9,]*\])" DsG_mrf5.js
```

3) 离线解密（对任意 official.* API 响应，含经 /api/proxy 转发的管理后台数据与 404 错误体）：
```python
from base64 import b64decode
from Crypto.Cipher import AES
KEY = bytes.fromhex("aa2ff4b85078b48e02f1b33c65dd04f19dcfc686a935e81ba03634dec1db0c33")
raw = b64decode(body.strip('"'))
c = AES.new(KEY, AES.MODE_GCM, nonce=raw[:12])
pt = c.decrypt_and_verify(raw[12:-16], raw[-16:])   # GCM tag 校验通过即算法/密钥正确
```

# 判据
- decrypt_and_verify 不抛 MAC 校验异常 → 密钥/格式正确。
- 解出 JSON 明文如：/api/userinfo→`{"code":6002,"msg":"未登录"}`；/api/proxy/media/download_url→`{"code":0,"data":{"url":"https://official.t1t1.com/files/...pdf","updater":"waka",...}}`；/api/health(404)→`{"code":6003,"msg":"资源不存在"}`

# 失败常见原因
- 响应体带引号没去掉 → base64 解码后长度/切分错误，先 `.strip('"')`。
- chunk 文件名 DsG_mrf5.js 是构建产物，重建部署后会换名：到 /nuxt/ 目录列新 chunk，grep `Uint8Array.from(\[` + `AES-GCM` 定位新密钥。
- 密钥若改为会话派生或移出前端 chunk，本方法失效（GCM tag 会全部失败）。
- 注意：本密钥**不适用**于 jiejie.fm 主站 /dcserv 报表密文体系（36 样本实测 tag 全失败，两套密钥独立），别混用。

# 影响定性
API 响应匿名本可直接拉取，加密层仅为反爬/反分析混淆；实际增量=任何第三方可离线解密全部 official.* 响应，含 /api/proxy 代理的管理后台（test-officialadmin.*）返回数据与错误体。严重度 low。