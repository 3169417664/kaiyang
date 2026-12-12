# 沙箱网关 /public/payment/paymentlink/info —— 未认证 NUL 字节触发未包装 pq 错误，回显 payment_links 全表 SELECT

## 一、前置条件

- 目标：沙箱业务网关 `gateway-sandbox.<root>` 与 `openapi-sandbox.<root>`（同一后端）。
- 两个主机**未纳入 Cloudflare Access**，直连即到业务网关，无 302 登录跳转。
- 不需要任何账号、Cookie、Authorization 或 API Key。

## 二、复现请求

```
GET /public/payment/paymentlink/info?url_key=%00 HTTP/2
Host: gateway-sandbox.<root>
User-Agent: Mozilla/5.0
```

同一 payload 打到 `openapi-sandbox.<root>` 返回逐字节相同的响应。

## 三、命中回显

```
HTTP/2 200
Content-Type: application/json

{"code":52,"message":"failed to query payment link: SELECT \"id\",\"link_id\",\"merchant_id\",\"title\",\"description\",\"image_url\",\"currency\",\"amount\",\"pricing_mode\",\"collect_name\",\"collect_email\",\"status\",\"url_key\",\"created_at\",\"updated_at\",\"usage_type\",\"order_id\" FROM \"payment_links\" WHERE \"url_key\"='\u0000' LIMIT 1: pq: invalid byte sequence for encoding \"UTF8\": 0x00","data":null}
```

泄露内容：

- 表名 `payment_links`
- 17 个列名及列顺序：`id, link_id, merchant_id, title, description, image_url, currency, amount, pricing_mode, collect_name, collect_email, status, url_key, created_at, updated_at, usage_type, order_id`
- ORM 生成的查询形态（按 `url_key` 取单行 + `LIMIT 1`）
- PostgreSQL 驱动原始错误 `pq: invalid byte sequence for encoding "UTF8": 0x00`

## 四、判据

**成立**：HTTP 200 + `code:52` + `message` 中出现 `failed to query payment link: SELECT ... FROM "payment_links" WHERE "url_key"='\u0000' LIMIT 1: pq: ...`。

**阴性对照（必做）**：

```
GET /health HTTP/2
Host: gateway-sandbox.<root>
→ HTTP/2 404
{"error_msg":"404 Route Not Found"}
```

网关对不存在的路由统一返回 `404 Route Not Found`。既然 `/health` 是统一 404、而 `/public/payment/paymentlink/info` 返回 200 + 结构化业务错误，说明后者是**真实注册的业务路由**，不是 catch-all 回显或边缘伪造响应。

**两主机同构确认**：同一请求分别打 `gateway-sandbox` 与 `openapi-sandbox`，响应体字节数完全一致（本目标为 417 字节）。

## 五、影响与价值

- 仅信息泄露：可无成本测绘 `payment_links` 表结构、列顺序与查询实现方式。
- 查询本身是参数化绑定（`WHERE "url_key"='\u0000'` 是绑定值，不是拼接），**不构成 SQL 注入**；也未见跨商户数据读取，故不升级为 IDOR。
- 对后续渗透的实际用途：拿到资金域数据模型（金额 `amount`、币种 `currency`、状态 `status`、计价模式 `pricing_mode`、使用类型 `usage_type`、订单关联 `order_id`）后，可用于 payment/order 系列端点的参数探测、IDOR 对照与字段语义推断。
- 同一产品线的生产商户接口 `/v2/acquiring/subscription/invoice/checkout` 存在同型缺陷（需商户 Ed25519 签名，见 `infini-openapi-v2-invoice-checkout-nul-byte-pq-error-leak`）。**本条的差异在于完全不需要任何凭据**，暴露面更大。

## 六、失败时的常见原因

| 现象 | 原因 |
|---|---|
| 302 到 Cloudflare Access 登录页 | 该主机被 Zero Trust 覆盖，去枚举未纳管的 sandbox / dev / gateway-* 子域 |
| 404 Route Not Found | 路径不存在或该环境未发布该路由 |
| 200 但 message 内无 SQL | 该端点已做错误包装（脱敏），换同族其它 `/public/*` 端点或参数 |
| %00 变成 %2500 | 工具对 query 二次编码；用 `--path-as-is` 或原始字节直发 |

## 七、泛化：未认证 Go/GORM + pq 服务的错误脱敏缺失探针

命中特征只有一条：**JSON 信封里的 message 出现 `pq: ...` 或完整 `SELECT ...`**。

探针优先级（零成本，按触发率排序）：

1. 字符串/ID 参数塞 NUL：`%00` → `pq: invalid byte sequence for encoding "UTF8": 0x00`
2. 非法 UTF-8 字节：`%ff` → 同类编码错误
3. 类型不匹配：uuid 列传非 UUID → `pq: invalid input syntax for type uuid`

触发条件很常见：handler 写成 `fmt.Errorf("failed to query xxx: %w", err)` 并整体塞进 `message` 返回，GORM 生成的 SQL 原文就随错误一起吐给客户端。**优先打免鉴权路由**（`/public/*`、`/open/*`、回调、健康检查旁的业务接口）与沙箱/预发环境 —— 这些面最常漏掉错误脱敏，也最容易漏掉 Zero Trust 覆盖。
