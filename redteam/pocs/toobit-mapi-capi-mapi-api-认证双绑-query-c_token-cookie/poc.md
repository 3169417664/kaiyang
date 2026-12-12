# Toobit 8 端点 cookie-only 鉴权阴性矩阵（uid=272708390，2026-11-12）

固定 Cookie 组合（au_token 短 TTL 过期后仍可用的长 TTL 凭据）：
`c_token; au_token_v2; user_id; account_id; d; __cf_bm; cf_clearance; _cfuvid`
（**au_token_v2 单独即可通过身份层**：JWT sub=uid，_et≈+48h；au_token 仅分钟级 TTL）

## 实测矩阵（每端点 a=query c_token+Cookie / b=去 query c_token、Cookie 不变）
| 端点 | a | b(cookie-only) |
|---|---|---|
| GET /capi/v1/asset/info?unit=USDT | 200 len=523 资产字段 | 400 {"code":30000} |
| GET /capi/v1/deposit/order_list | 200 [] | 400/30000 |
| GET /capi/v1/withdraw/address_list | 200 [] | 400/30000 |
| GET /capi/v1/futures/account/account_leverage | 400 code=30002 缺参 | 400/30000 |
| GET /capi/v1/transfer/available | 400 code=30002 缺参 | 400/30000 |
| GET /bapi/v1/user/api-keys (bapi) | 200 [] | 400/30000 |
| GET /capi/v1/user/v2/info | 404 | 404 |
| GET /capi/v1/asset/balance_flow | 404 | 404 |

## 结论
- **不存在 cookie-only 鉴权的敏感只读端点**：每个 handler 都强制 query c_token 与 Cookie 一致性；30000 响应会 Set-Cookie 清 au_token/c_token/au_token_v2/user_id/account_id，但服务端会话不销毁（后续基线仍 200）。
- 因此 `;.css` 缓存欺骗**无法升级为「路径可预测/固定 lure URL」**：缓存键含完整 query（c_token+r），攻击者仍须先掌握受害者那条确切 URL。
- 404 的两条路径在本 vhost 不存在（语料字面量来自其它版本，非鉴权差异）。
- 对照：仅带 au_token_v2 + query c_token 即 200，说明身份层只看 au_token/au_token_v2；改 user_id cookie 或翻转 query c_token 单字符 → 400/30000 且不烧会话。

## 证伪条件
任一端点 b 态 200 且返回 userId 数据 → 本矩阵作废（本轮 8 端点均未出现）。
