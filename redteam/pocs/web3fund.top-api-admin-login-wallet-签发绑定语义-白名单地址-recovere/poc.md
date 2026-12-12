# /api/admin/login/wallet 绑定语义（negative）

## 请求形态（bundle 原文 index-pfZSg6my.js）
- baseURL: https://api.web3fund.top/api
- POST /admin/login/challenge  {"address":"0x.."} → {"nonce","address","allowedAddress","success","message","expiresAt"}
- 浏览器 signMessage(message)  = EIP-191 personal_sign（encode_defunct(text=message)）
- POST /admin/login/wallet {"address","nonce","signature"} → {"token","user"}；失败 {"success":false,"error":...}

message 模板：
Labubu Admin Wallet Login
Address: 0x5a00f9fd6dc9c468444dfc38fb9e02396cc394e0
Nonce: <32hex>
Expires At: 2026-11-12T08:54:43.063Z
This signature grants admin access to the management system.

## 实测矩阵（4 发，13s 间隔，curl --noproxy '*'）
1. challenge{0xA6Ba…293c} → 403 Wallet not allowed
2. challenge{0x5A00…394E0} → 200 nonce=2cf25c93… message=上模板
3. wallet{address:0x5A00…394E0, nonce:2cf25c93…, sig:我方私钥对 message 有效签名(recover=0xA6Ba…)} → 401 Signature verification failed
4. wallet{address:0xA6Ba…293c, nonce:同一 N, sig:同一} → 403 Wallet not allowed

## 判据
- ③ 若非过期 nonce 却返回 "Signature verification failed" 而非 "Invalid or expired login challenge" → 签名被真正验过，recovered≠期望地址 → 存在 signer==白名单地址强校验。
- ④ 在 ③ 已消耗 nonce 后仍 403 而非 challenge 失效 → 提交地址白名单判定先于 nonce 查找。
- 三态错误串：Invalid wallet signature(格式) / Signature verification failed(recovered 不匹配) / Wallet not allowed(不在白名单)。
- nonce 单次使用：失败一次即烧掉（#6868 实测同一 nonce 第二次 → Invalid or expired login challenge）。

## 回捡条件
新构建改 login 流程 / challenge 响应新增字段 / 拿到 adminWallet 私钥或服务端 JWT 私钥。