# RefillArena GET /api/orders/{id} 匿名触发未捕获 Mongoose CastError（回显内部模型名 Orders）

## 一句话
匿名（零 Cookie / 零 Authorization）向 `GET /api/orders/{非24位hex串}` 投一次请求即得 500/163B，未捕获的 Mongoose CastError 原样直出：泄露后端为 Mongoose、订单集合模型名 `Orders`、字段路径 `_id`、以及原始入参。零凭据、零状态变化，属信息泄露。

## 前置条件
1. 零账号 / 零 Cookie / 零 Authorization（同请求带自有会话响应逐字节相同 → 与身份无关）。
2. **必须直连**：`curl --noproxy '*'` 或 python `requests` 配 `Session.trust_env=False`。该站经平台 mitm 代理 TLS 握手失败（走代理得到 000 = 假阴性）。
3. 无需合法订单号；触发点是「24 位非 hex 字符串」。

## 复现步骤

### 1) 匿名触发（核心证据，零 Cookie）
```bash
curl -sS --noproxy '*' 'https://<target>/api/orders/zzzzzzzzzzzzzzzzzzzzzzzz'
# （zzz… = 任意 24 位非 hex 字符串）
# → HTTP 500 / 163B
# {"message":"error fetching order data",
#  "error":"Cast to ObjectId failed for value \"zzzzzzzzzzzzzzzzzzzzzzzz\" (type string) at path \"_id\" for model \"Orders\""}
```

### 2) 同轮对照（证明非统一拦截 / 非通配回显，三态字节可分）
```bash
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' 'https://<target>/api/orders/%7B%7D'
# → 404 / 29B {"message":"order not found"}

curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' 'https://<target>/api/orders/00859088'
# → 200 / 797B 完整订单投影（payment_status/payment_amount_usd/products/createdAt 等 21 字段）
# 注意：本端点匿名读投影是既有结论（kb#848 refillarena-orders-orderid-unauth-idor-full-object），本条不重复主张。
```
三态对照：
- 24 位非 hex 串 → 500/163B CastError（只在进入 ObjectId 转换分支时出现）
- 未知 8 位号 / 字面 `{}` → 404/29B
- 合法 8 位号 → 200 投影
⇒ 500 是数据相关的确定性异常分支，稳定重放，不是统一错误层。

## 判据速记 / 失败时常见原因
| 观察 | 含义 |
|---|---|
| 500/163B + CastError 原文 | 未捕获的 Mongoose 异常直出（模型名 Orders + _id 路径） |
| 任意字符串均同状态码/长度 | 统一错误层 → 本条不成立 |
| 合法订单号也 500 | 站点已改/已修复 |
| curl 000 / TLS 失败 | 走了 mitm 代理，必须 `--noproxy '*'` 直连 |
| 24 位合法 hex（ObjectId 形态）未知单 | 走正常查询分支（通常 404）——触发点必须是「非 hex」 |

## 影响与边界（如实）
- 泄露内容仅为后端实现线索：模型名 `Orders`、字段路径 `_id`、Mongoose/ObjectId 类型校验行为；不含任何用户数据、卡码、邮箱、金额。
- 与 kb#1149（`/api/orders/{key}/invoice` 的 CastError，**需登录**）同类，但本条**匿名可达**（invoice 路径匿名恒 401/24B），是新增的零凭据信息泄露通道。
- 无状态变化、未突破鉴权（同路径匿名读投影本身是 kb#848 的既有结论）。
- 价值：零成本确认后端为 Mongoose 且订单集合模型名 Orders，供后续 API 契约推断。
- 定级 low。

## 证伪条件
把 24 位非 hex 串换成任意字符串均得同一状态码/长度（统一错误层），或合法订单号也 500 → 本条不成立。实测三态分明（500/163B vs 404/29B vs 200/797B），排除。