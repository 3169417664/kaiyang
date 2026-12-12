# oyunfor.com POST /orders/siparisTamamla —— 生产调试 JSON 回显（info-expose, low）

## 结论
未鉴权即可触发该端点的调试分支，返回：
```json
{"post":null,"session":null,"tokenref":"<每次随机的32hex>"}
```
- `post`：原样回显调用方提交的 body（调试回显）。
- `session`：调用方**自身**会话的稳定指纹（存在且有效的 PHPSESSID 才有值），可用于判断会话存在性/有效性，但**不能当 PHPSESSID 使用**。
- `tokenref`：每次请求随机；前端 `orders.js` 命中该字段即走 `LANG("csrfmesaj")` 中止 ⇒ 本质是「CSRF 校验失败」分支的调试回包，**不是会话/令牌泄漏**。

过了 CSRF 校验的业务分支强制会员登录（`{"status":2,"msg":"Üye Girişi Yapmalısınız"}`），无订单创建、无金额处理、无跨用户数据。故定 low；不构成资金篡改，也不构成管理员/服务器权限。

## 前置条件
- 目标 HTTPS 可达，零账号 / 零 Cookie。
- 出口 IP 固定（会话指纹对照需要同一会话多次请求）；不要用逐请求换 IP 的代理池。
- 执行机有全局代理/TUN 时必须 `--noproxy '*'`，否则代理页会改写状态码与 body，造成假阳/假阴。
- 前端路由参考：`orders.js`（约 579B）中
  `$.ajax({type:"POST", url:site_url+"orders/siparisTamamla", data:FormData(csrf=meta csrf_token), contentType:!1});`
  响应含 `tokenref` 即中止。

## 复现步骤

### 1) 零凭据单发定性（74B）
```http
POST /orders/siparisTamamla HTTP/1.1
Host: <target>
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36
Content-Length: 0
```
→ `200`，`Content-Type: text/html; charset=utf-8`
```json
{"post":null,"session":null,"tokenref":"9bf09a35896f5172755fc3ea2276ac41"}
```
多发几次：`tokenref` 每次不同 ⇒ 随机值，不是固定密钥。

### 2) post 字段原样回显（调试证据）
```http
POST /orders/siparisTamamla HTTP/1.1
Host: <target>
Content-Type: application/x-www-form-urlencoded

csrf=deadbeefdeadbeefdeadbeefdeadbeef
```
→ `200`（93B）
```json
{"post":"deadbeefdeadbeefdeadbeefdeadbeef","session":null,"tokenref":"936bd5eb27db35f647ef3b02bd8c34b7"}
```

### 3) session 字段 = 调用方自身会话指纹（非会话 ID 泄漏）
- 先 `GET /sepetim`（或 `/kayitol`）拿 `PHPSESSID`。
- 带该 Cookie 空 POST → 84B，`session` 为该会话的稳定哈希：
```json
{"post":null,"session":"38a2d85455076b1985d60978486f349e","tokenref":"..."}
```
- 同一 PHPSESSID 连续 4 次请求，`session` 值恒定。
- **反证**：把回显的 `session` 值当 `PHPSESSID` 使用（或自选固定 PHPSESSID、或只带 `InBasket` 类 Cookie）→ `session` 复归 `null`，`GET /hesabim` 404 ⇒ 该值不是可用会话凭据。

### 4) 对照：CSRF 通过后是强制登录闸门（证明无业务面）
```http
# 从 GET /sepetim 的 <meta name="csrf_token" content="..."> 取新鲜 token
POST /orders/siparisTamamla HTTP/1.1
Host: <target>
Content-Type: multipart/form-data; boundary=----b
Cookie: PHPSESSID=<由 /sepetim 下发>

------b
Content-Disposition: form-data; name="csrf"

<新鲜 csrf_token>
------b--
```
→ `200`（63B）
```json
{"status":2,"msg":"Üye Girişi Yapmalısınız"}
```
- 同一 token 重放 → 回 101B 调试体 ⇒ csrf 一次性且绑会话。
- 附加订单字段（`tutar=1.5&amount=1.5&productID=6043` 等）仍回同一 63B 登录闸门 ⇒ 未鉴权无法建单/改金额。

### 5) 路由真实性判别（排除 catch-all 假阳）
该站 POST 对未知路径统一回 `200` + 0 字节，因此**只有非零 body 才算命中处理器**：

| 请求 | 结果 | 判读 |
|---|---|---|
| `GET /orders/siparisTamamla` | 404，约 42KB「Sayfa Bulunamadi」应用页 | GET 未注册 |
| `POST /orders/siparisTamamla` | 200，74~101B JSON | 真实处理器 |
| `POST /orders/<随机方法>` | 200，0B | 方法不存在 |
| `POST /<不存在控制器>` | 200，0B | 控制器不存在 |

候选方法枚举时（本次 45 个）仅 `siparisTamamla` 返回非零体。

## 判据
1. 空 POST 返回 `{post,session,tokenref}` 且 `tokenref` 每次随机 ⇒ 命中调试回显分支。
2. urlencoded/表单输入出现在 `post` 字段 ⇒ 确认是回显而非业务响应。
3. 带有效 PHPSESSID 时 `session` 非 null 且同会话恒定，把该值当 Cookie 用时失效 ⇒ 仅为指纹，不升级为会话劫持。
4. 过 CSRF 后统一 63B 登录闸门 ⇒ 无订单/资金面，不得写成篡改。

## 影响边界（为什么是 low）
- 泄露内容仅限：调用方自己的输入；调用方自己会话的稳定指纹；每次随机的 `tokenref`。
- 无跨用户数据、无订单号、无金额、无管理员数据。
- 价值点：调试分支在生产环境开启（信息暴露面）；`session` 可作为「会话是否存在」的 oracle；可作为后续审计的入口指纹。

## 与其他条目的关系（重要，避免重复计分/重复定性）
- `www.oyunfor.com 无游客订单查询/物流追踪面…`（KB#27967，polarity=negative，recon）：同端点，用于说明**不存在**游客订单读取/篡改面，且明确 `tokenref` 是 CSRF 失败回包。本条不与之冲突，是对该端点的**正向信息泄露记录 + 复现判据**。
- 报告时二者合并叙述：路由真实存在（本条）→ 业务分支需登录、无资金面（KB#27967）→ 最终定 low info-expose。