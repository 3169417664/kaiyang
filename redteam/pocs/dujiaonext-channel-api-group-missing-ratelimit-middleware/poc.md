# Dujiao-Next v1.3.0 `/api/v1/channel/*` 整组缺失限流（认证面缺纵深）

## 一句话结论

`/api/v1/channel/*` 全组 31 条路由**只挂 `ChannelAPIAuthMiddleware`，未挂任何 `RateLimitMiddleware`**；同源码 `/upstream` 组显式挂载 60 次/60 秒限流形成对照。线上 20 发零 429 佐证。属"认证面缺少限流纵深"，不是可执行越权。

## 前置

- 无需账号 / Cookie / Authorization。
- `curl -sk --noproxy '*'` 直连（平台流量代理会破坏该目标 TLS → 假阴性）；串行 ≥2s。
- 本地留存 Dujiao-Next v1.3.0 源码用于对照（决定性证据来自源码行号，不是"没观察到 429"）。

## 复现

### S1 端点存在且要签名鉴权（缺头即 401）

```bash
H='https://<dujiao-next-host>'
curl -sk --noproxy '*' -D - "$H/api/v1/channel/me" -H 'Accept: application/json'
# 期望：HTTP/2 401
# content-type: application/json; charset=utf-8
# content-length: 132
# {"status_code":401,"msg":"非预期","error_code":"channel_client_unauthorized","request_id":"..."}
```

### S2 源码对照（决定性判据）

```bash
grep -n "channelAPI\|RateLimitMiddleware\|upstreamAPI" internal/router/router.go
# 215: upstreamAPI := apiV1.Group("/upstream")
# 216: upstreamAPI.Use(RateLimitMiddleware(redisClient, upstreamAPIRule, KeyByUpstreamApiKey))
# 217: upstreamAPI.Use(UpstreamAPIAuthMiddleware(c.ApiCredentialRepo))
# 232: channelAPI := apiV1.Group("/channel")
# 233: channelAPI.Use(ChannelAPIAuthMiddleware(c))
#    → 235-271 注册 31 条路由（/me、/telegram/*、/identities/*、/affiliate/*、
#      /catalog/*、/orders*、/payments*、/wallet*），之后没有任何 Use
```

补充核对：

```bash
grep -n "\.Use(" internal/router/router.go
# 全量仅 70-74（全局 RequestID/Recovery/Logger/CORS/CallbackRoute）、87、134、183、216-217、233、288
# → channel 组不存在第三条 Use，无隐藏限流
```

限流规则定义在 `router.go:57-63`：`Prefix=...:rate:upstream_api, WindowSeconds=60, MaxRequests=60, BlockSeconds=30`。
`internal/router/rate_limit.go:136-147` 定义了 `KeyByIP=c.ClientIP()` 与 `KeyByUpstreamApiKey`（读 `Dujiao-Next-Api-Key` 头，空则回退 ClientIP），二者在 channel 组**均未被引用**。

### S3 线上旁证（20 发，≤20 发硬约束）

```bash
# ① 3 发完全不带 Dujiao-Next-Channel-Key/Timestamp/Signature
for i in 1 2 3; do curl -sk --noproxy '*' -o /dev/null -w '%{http_code} ' "$H/api/v1/channel/me"; done
# ② 13 发：每发独立随机 32 hex key + 当前 unix 秒 + 随机 64 hex 签名
# ③ 4 发：同一把随机 key，换 X-Forwarded-For: 198.51.100.21/.22/.23/.24
# 统计期望：20/20 HTTP 401、content-length 恒 132、error_code 恒 channel_client_unauthorized
#           零 429、无 Retry-After、无 RateLimit-* 头
```

## 判据

- **成立**：源码中 channel 组只有一条 `Use(ChannelAPIAuthMiddleware)`，其后注册的 31 条路由无任何限流中间件；对照 upstream 组在鉴权前显式挂 `RateLimitMiddleware(..., 60, 60)`。
- **旁证而非证明**：线上 20 发/约 62 秒零 429 与结论吻合，但按 upstream 同族阈值（60 次/60 秒）20 发本就在阈值内，**实测单独不足以证明无限流**。要实测打穿需 >60 发/60 秒，通常超出授权预算（≤20 发），不要为了"看到 429"越界。
- **不可升格为越权**：channel key 与 secret 均为 `crypto/rand` 32 字节 hex（256 bit，见 `service/channel_client_service.go:44-56`），不可字典/暴力；且缺头、时间戳过期、key 不存在、签名不符四类错误全部塌缩到同一 `401 channel_client_unauthorized`（132B，文案与长度一致），**没有 key 存在性 oracle**。
- 放大器（只记机理，不做压力验证）：`ChannelAPIAuthMiddleware` 在 key 非空时先经 `FindByChannelKey` 打一次 DB 查询（无效 key 也查），无限流意味着该查询可被无成本高频触发。**不要做 DoS 验证。**

## 失败/误判的常见原因

1. **只靠线上计数下结论**：小样本零 429 不能证明无限流（阈值内本就不会触发），必须以源码 `Use` 链为准。
2. **走代理**：该目标经平台 mitm 代理会 TLS 失败 → 先用 `--noproxy '*'` 验证可达性，否则会把"连不上"当成"没限流"。
3. **把 401 文案当 key 有效性判据**：四类错误同形，不看文案差分就断言"key 有效/无效"是错的。
4. **补限流后仍不牢**：若后续该组补上 `KeyByIP` 类限流，按同产品既有结论（Gin 默认 `trustedProxies` 含 `0.0.0.0/0`，`KeyByIP` 直取 `X-Forwarded-For`），换 XFF 即可重置计数桶 —— IP 层兜底即便补上也可绕过。

## 定级

low：真实后果是"签名鉴权面缺少限流纵深"，无可枚举凭据、无越权数据面。