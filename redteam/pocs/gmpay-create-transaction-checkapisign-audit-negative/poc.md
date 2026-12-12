# 结论
`POST /payments/gmpay/v1/order/create-transaction` 的 `middleware.CheckApiSign()`（router.go:83）在零凭据下不可绕过。六项判据五项无缺陷、仅"防重放"缺 timestamp/nonce，且该缺陷不产生签名伪造能力。**不要再用"猜默认 secret / 空 secret / 跳过验签"的思路重复打这条路由。**

# 关键代码事实（v2.0.0）
- 签名串 = body 全量字段（JSON 或 form），`MapToParams` 仅跳过 `signature` 与空值，ASCII 排序拼 `k=v&`；密钥 = `api_keys.secret_key`。
- `data.GetEnabledApiKey(pid)`：`WHERE pid=? AND status=1 LIMIT 1`，`row.ID==0 → 401`。
- 比较：`subtle.ConstantTimeCompare`。
- 所有失败分支同一响应：HTTP 401 + `{"status_code":401,"message":"signature verification failed"}`。
- secret 生成：`crypto/rand` 32 字节 hex；PID 起点 1000；无 env 回退（注释明确 EPAY_PID/EPAY_KEY 已删）。
- `wiki/API.md` 的 `epusdt_secret_key` 是文档算例（复算签名 = 文档示例 6f874b19…0059d），不是种子值。

# 唯一可继续碰的两个点（都需要已有合法 secret 或另一实现）
1. form 分支签名只覆盖 body，而 Echo v4.6.0 binder 对 form 用 `c.FormParams()`（query+body 合并）→ 只出现在 query 的字段"未入签却被绑定"；须持 key 才能签 body，影响面=持 key 商户可越权写 notify_url/redirect_url 等。
2. `POST|GET /payments/epay/v1/order/create-transaction/submit.php`（router.go:98-229）是内联 MD5 验签、另取 query+form 参数、含 type 选择器与 token/network/currency 回退，是独立实现，值得单独审。

# 证伪条件
- pid=1000 + 任一猜测 secret 得到非 401；
- 存在 `secret_key` 为空串的 api_keys 行（需 DB 只读面）；
- 出现绕过 CheckApiSign 的同 handler 路由（全仓 grep 仅 router.go:83 一处，无 method-override/trailing-slash 中间件）。