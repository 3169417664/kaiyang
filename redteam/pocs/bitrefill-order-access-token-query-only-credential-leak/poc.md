# 订单详读端点 accessToken 只能经 URL query 传递 → 凭据与明文 PIN 经 Referer/日志泄露

## 一句话结论

`GET /api/accounts/order/{order_id}` 的 accessToken **唯一有效载体是 URL query**：

- 同一 token 放 `Authorization: Bearer` → `404 / 50B {"message":"Order not found","status":"not_found"}`（等同未提供凭据）
- 同一 token 放 `?accessToken=` → `200 / 3929B` **完整订单对象**，含 `pinInfo.pin` 明文与 `accessToken` 本身
- 该 200 响应与「带登录会话」基线 **sha256 逐字节相同** ⇒ 零 Cookie 即可凭 URL 换回明文卡码
- token 无过期字段；前端契约也只有 query 拼接（`/accounts/order/${id}?accessToken=`）

⇒ 凭据必然落入浏览器历史、Referer、CDN 与源站 access log；一次 URL 泄露即可零 Cookie 换回真实兑换码/PIN。

## 诚实边界（必须先做，否则会把本条误升级成 IDOR）

对同一 order_id 做三态对照：

| 输入 | 响应 |
|---|---|
| 错 token `?accessToken=<随机20位>` | 404 / 50B |
| 不存在的 24hex 订单 | 404 / 50B |
| 完全无 token（含只带 Bearer 头） | 404 / 50B |

三者 **sha256 逐字节同构** ⇒ 无 token oracle、无订单存在性 oracle。
accessToken 强绑定单个订单，凭 order_id 无法直读 ⇒ 缺陷是「凭据传输位置」，不是访问控制读取。

## 前置条件

1. 一个自有账号的一笔自有订单（order_id 为 24 位 hex ObjectId）与该订单自己的 accessToken
   （可从订单列表、发票对象或订单链接取得）。
2. 美国出口（非美出口可能 country_block 或被风控拦截）。先自检：
   ```bash
   curl -sS --noproxy '*' https://<host>/cdn-cgi/trace | grep -E '^(ip|loc)='
   # 必须 loc=US
   ```
3. 无需任何 Cookie / 登录会话 / Authorization 头。
4. 全程 `curl -sS --noproxy '*'` 直连（走本机代理会改写或中断）。

## 复现步骤

### S1 证明 Bearer 头被忽略

```bash
curl -sS --noproxy '*' -D - \
  -H 'Authorization: Bearer <TOKEN>' \
  -H 'User-Agent: <Chrome/131 UA>' \
  "https://<host>/api/accounts/order/<ORDER_ID>"
```

期望：`HTTP/2 404` / `LEN=50` / `{"message":"Order not found","status":"not_found"}`

### S2 证明只有 query 生效，且零 Cookie 换取明文 PIN

```bash
curl -sS --noproxy '*' -D - \
  -H 'User-Agent: <Chrome/131 UA>' \
  "https://<host>/api/accounts/order/<ORDER_ID>?accessToken=<TOKEN>"
```

期望：`HTTP/2 200` / `LEN≈3929`，正文含

```json
{"id":"<ORDER_ID>","paymentReceived":true,"delivered":true,
 "pinInfo":{"pin":"<REDACTED>"},
 "accessToken":"<REDACTED>"}
```

判据：该响应与「带自有登录会话读同一订单」的基线 **sha256 完全相同** —— 说明 URL 里的 token 就是全部凭据。

### S3 三态同构（排除 oracle / IDOR）

```bash
# a) 错 token
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' \
  "https://<host>/api/accounts/order/<ORDER_ID>?accessToken=AAAAAAAAAAAAAAAAAAAA"
# b) 不存在的订单
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' \
  "https://<host>/api/accounts/order/<24位hex全f>"
# c) 无 token
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' \
  "https://<host>/api/accounts/order/<ORDER_ID>"
```

三态必须同为 `404 / 50` 且 sha256 一致；任一分叉即改判为访问控制读取并升级。

### S4 同后端第二入口复核

```bash
curl -sS --noproxy '*' -D - "https://api.<domain>/v1/rebeca/order/<ORDER_ID>"
# 无 Cookie / 无 Authorization / 无 query
```

期望：与 S1 完全同构（404 / 50B）⇒ 内部命名空间与 www 同一 handler、同样要求 accessToken，无鉴权降级。

### S5 前端契约佐证（证明「设计如此」而非偶发）

抓订单页 chunk（`/_next` 或等价静态目录下的 orders-*.js），grep：

```bash
grep -oE '/accounts/order/[^"'"'"']*' <chunk>.js
# → /accounts/order/${id}?accessToken=
```

只有 query 拼接、无 header 下发路径 ⇒ 与 S1/S2 的实测一致。

## 影响链

1. **token 无过期** ⇒ 一旦落入 URL 日志即长期可用。
2. **URL 里的凭据必然被多路记录**：浏览器历史、外跳时的 Referer、CDN/源站 access log、APM/监控、客服工单截图。
3. **拿到 token 后可零 Cookie 换明文 `pinInfo.pin`**：真实品牌订单即为真实兑换码/卡密，等价于凭据直接外流。
4. 已实测更换出口 IP 后 token 仍有效（不绑定会话/IP）。

## 失败时的常见原因

1. **走本机代理** → 请求被改写或中断，得 000/异常响应。必须 `--noproxy '*'`。
2. **出口非美国** → country_block / 风控页，把正常 404 混淆成「token 无效」。
3. **只测 query 不测 header** → 无法证明是「载体位置」缺陷还是普通鉴权缺失。
4. **不做三态同构对照** → 容易把「能读到自己的订单」误报成 IDOR；本条的成立点恰恰是三者同构。
5. **token 抄错/订单号抄错** → 与「错 token」同形，无法区分。先确认能用同一 token 拿到 200。

## 定级

**medium（info-expose）**：不是匿名可直接越权，但一旦 URL 以任何方式外泄（Referer / 日志 / 截图 / 浏览器历史），
即可在零 Cookie、换 IP 的条件下换取明文卡码；且 token 无过期、无轮换，泄露后果长期存在。
修复方向：改为 `Authorization: Bearer` 或 POST body 传 token；token 加过期与轮换；日志侧对 query 脱敏。