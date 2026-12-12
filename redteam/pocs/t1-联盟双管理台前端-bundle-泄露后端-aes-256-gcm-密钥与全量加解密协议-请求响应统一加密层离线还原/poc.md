# 前置条件
- 无需任何账号/凭据，管理台 SPA 与 JS bundle 匿名公网可下载
- 仅 python3 + cryptography（pip install cryptography）即可完成解密验证

# 一、提取密钥与解密器（bundle 静态分析）
1) GET https://test-opsadmin.devadcs01.top/ → 200，Vue/Vite SPA，从 HTML 提取 bundle 引用名（如 /assets/index-KltacP7U.js）
2) GET https://test-opsadmin.devadcs01.top/assets/index-KltacP7U.js → 200 ~685KB
3) grep 'Uint8Array.from' → 命中 32 字节密钥字面量：
   const key$1=Uint8Array.from([212,6,175,222,202,186,165,27,241,254,5,158,127,155,253,209,188,82,144,254,156,239,105,147,45,22,254,254,235,29,187,42])
   hex: d406afdecabaa51bf1fe059e7f9bfdd1bc5290fe9cef69932d16fefeeb1dbb2a
4) grep decryptFromJavaGcm / encryptForJavaGcm → 解密器：
   密文格式 = base64(nonce12 || ct_and_tag)；nonce=b64[:12]，密文体=b64[12:]，AES-GCM 无 AAD
   Alova 拦截器：所有响应统一走 decryptFromJavaGcm，所有 POST 请求体统一走 encryptForJavaGcm
   说明双管理台（行为分析运营台 + 广告 SSP 管理台）共用同一后端加密体系

# 二、验证后端确实使用该密钥（真实解密回显）
1) 构造加密请求体：
```python
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
import os, base64
key = bytes([212,6,175,222,202,186,165,27,241,254,5,158,127,155,253,209,188,82,144,254,156,239,105,147,45,22,254,254,235,29,187,42])
nonce = os.urandom(12)
ct = AESGCM(key).encrypt(nonce, b'{}', None)
body = base64.b64encode(nonce + ct).decode()
```
2) POST https://test-adadmin.devadcs01.top/api/admin-api/auth/v1/ops/user/login
   Content-Type: text/plain;charset=UTF-8
   Origin: https://test-adadmin.devadcs01.top
   Body: <上面生成的 base64>
   → 404，101B base64 密文：
   amSqdPk/LFR1Z+9LjUM2ntlCbCUC8lG4+U/G23nlG/4mbtyt8DT0sWEahr5zKLugvAkX5nW4CoyZpxnSLDiqXRzhrAIQrebJ2fQ
3) 离线解密响应：
```python
raw = base64.b64decode(resp_body)
AESGCM(key).decrypt(raw[:12], raw[12:], None)
```
   → GCM tag 校验通过，输出 {"code":1,"msg":"资源不存在","data":null}
4) 同域 /api/admin-api/system/common/appDownBox → 200 81B → 解出 {"code":10,"msg":"非法token"}
   （code 10 非法 token 说明该端点存在、在鉴权墙内，token 体系可用）

# 三、判据（什么算验证成功）
- bundle 中能提取到 32B 密钥字面量 + GCM 解密函数
- 用该密钥对后端真实响应解密，GCM tag 校验通过且输出合法 JSON（这是硬判据——tag 校验通过证明线上后端用的就是这把密钥）
- 影响：任何第三方可离线解密/伪造管理台全部请求与响应；持任一有效 token 即可完整还原商户/广告投放/行为分析数据面；泄露管理 API 结构与登录面 /api/admin-api/auth/v1/ops/user/login

# 四、失败常见原因
- GCM 解密报 InvalidTag：密文格式理解错误——nonce 是 base64 解码后的前 12 字节，不是前 12 个 base64 字符
- 该密钥对 /dcserv（报表服务）密文全阴性属正常：两套服务密钥独立，报表密钥不在任何公开前端产物中，别用这把钥匙死磕报表密文
- 若后端响应改用会话协商密钥、或 bundle 下架密钥字面量/升级混淆，本结论失效（重新拉最新 bundle 找新 key）

# 五、附带情报
- test-opsadmin：行为分析运营管理台（行为漏斗/路径分析/热力图/数据概览/商户管理）
- test-adadmin：广告 SSP 管理台（bundle 内嵌 SSP-V2 路由模块）
- 两台共用 /api/admin-api/* 前缀与统一加密层