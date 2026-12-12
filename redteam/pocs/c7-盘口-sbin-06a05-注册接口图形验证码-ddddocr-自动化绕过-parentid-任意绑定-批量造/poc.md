# C7 盘口 06A05 注册接口：图形验证码 OCR 自动化绕过 + parentid 任意绑定批量造号

> 与 NG 盘口（kb id=491，01A02 验证码/邀请码双零校验）同类但**不是同一条路**：C7 栈服务端**确实校验**图形验证码（对照组见 §4），绕过靠 ddddocr 离线识别而非漏校验。遇到同族盘口先判断走哪条：取图端点存在且注册报「验证码错误」类回显 → 走本文 OCR 链；直接不校验 → 走 kb 491。

## 1. 前置条件

- 无需既有账号，零门槛。
- 出口 IP/地域：CDN 有地域 403 门禁，请求头带 `X-Forwarded-For: 223.5.5.5` + `sign-device: h5` 即可直连（--noproxy）。
- 本地依赖：`pycryptodome`（AES-256-CBC）、`ddddocr`（离线 OCR）、`requests`（同一 Session 贯穿全程）。
- 前端 AES 协议（从前端 JS 逆向得到，与 NG 栈同源）：
  - key = `SHA256('49KdgB8_9=12+3hF')`（32 字节）
  - IV = 16 字节全 `0x00`，PKCS7 填充，输出 base64
  - 报文格式：`jkid=<业务码>&jkparam=<AES(JSON)>`，JSON 内 `is_encryption:"1"`

## 2. 复现链（六步）

1. **拿 PoW 挑战**：`GET /v1/get_captcha` → `{"token":"MTc3...","diff":18}`。本地求 nonce 使 `sha256(token+nonce)` 十六进制以 4 个 `0` 开头（diff=18 秒解，实测 0.05s，不构成阻碍）。
2. **取图形验证码（关键：同一 requests.Session）**：
   `GET /src/index/get_img_code?username=<目标用户名>&t=<毫秒时间戳>`
   → 200 image/png（实测 1416B，160x50 纯数字 4 位），响应 `Set-Cookie: PHPSESSID=...; sl-session=...`。
   **验证码按 username 下发并绑定在服务端 PHP 会话上**。
3. **OCR**：`ddddocr.classification(png_bytes)` → 实测首轮即识别出 `"4397"`，无需人工兜底。
4. **注册**：`POST /sbin?jkids=06A05`，`Content-Type: application/x-www-form-urlencoded`（或 application/json 亦可），头带 `X-Forwarded-For: 223.5.5.5`、`sign-device: h5`：
   ```
   jkid=06A05&jkparam=<AES(JSON)>
   JSON = {"username":"<AES(用户名)>","password":"<AES(密码)>","is_encryption":"1",
           "parentid":"999999999999","code":"<OCR结果>","nonce":<n>,"hash":"<h>","token":"<token>"}
   ```
   成功判据：`200 {"root":{"code":"1","message":"","result":[{"h5_domain":"https://h5.xxx"}]}}`。
   **注意 username/password 字段值也要按同一 AES 协议加密后再放进 JSON**，parentid 传不存在的 `999999999999` 同样被接受（任意上级绑定）。
5. **登录取会话**：`POST /sbin?jkids=01A01`，`jkparam={"is_encryption":"1","username":"<AES>","password":"<AES>","device":"h5","channel":"1_2","is_cloud":""}` → `code:"1"`，`result[0]` 含 `uid`、`nickname`、`needCheckPhone:0`、`sign_token`、`sign_password`、`nim_token` 全套会话凭据。即：批量造号后每个号都是可用合法会话。
6. （地域门禁提示）若 01A01 回 `code:"0" "您所在区域已被限制登录"`，按 kb id=496 换任意 CN 出口代理重发即可。

## 3. 批量化要点

- 每个新用户名：新建或复用同一 Session（PHPSESSID 绑定验证码），取图 → OCR → 提交间隔 < 数秒（验证码有有效期，实测过期文案「验证码已过期」）。
- OCR 识别错时服务端回「验证码错误」类文案，直接重新取图重试即可，无锁定/无频控 observed。
- 用户名任意（如 `<随机8位>`），密码任意，注册即登录，`needCheckPhone=0` 无手机强制验证。

## 4. 对照组 / 证伪条件（判断是否还成立）

- `code=""` → `{"code":"0","message":"请输入验证码"}`；`code="9999"` → `{"code":"0","message":"验证码已过期"}`。两条对照证明服务端校验真实存在、OCR 结果确为有效验证码。
- 证伪条件：同 username 重新取图后 OCR 结果仍报「验证码错误」→ 说明绑定/偏差容忍收紧；`parentid=999999999999` 被拒 → 任意绑定不成立。

## 5. 失败常见原因

- **取图与提交不同 Session**（PHPSESSID 不一致）→ 必报验证码错误/过期；必须同一个 `requests.Session`。
- jkparam JSON 里的 username/password 没做内层 AES，只加密了外层 → 参数解析失败。
- PoW 的 nonce/hash/token 缺失或不匹配 → 换算后重算（diff=18 只要求 4 个前导 0）。
- 境外/机房 IP 直连 403 → 补 `X-Forwarded-For: 223.5.5.5`；仍不行挂 CN 代理。
- 验证码取了但隔太久才提交 → 过期，重新走 2-3-4。
