# 事务邮件 x-origin 头值 HTML 属性注入（输出编码缺失）

## 一句话
`x-origin` 请求头的值被服务端当作"邮件里链接的站点域名"直接拼进事务邮件 HTML 模板，**未做 HTML 属性转义**。因此可以控制官方发件人（如 `support@<主域>`）邮件正文中的 HTML 结构与链接域。

## 前置条件
- 目标用户中心支持 `x-origin` 头（前端多域名/多语言站点共用同一后端时的常见设计）。
- 自建低权限账号（用于 `/user/email/send` 的 Bearer）。
- 自有收信通道（mail.tm / 自建 catch-all 均可），只收自建账号的邮件。
- 无明显 WAF/频控；建议 pacing ≥ 4s。
- 目标邮件模板在"生成链接"和"渲染 HTML"两处都不转义。

## 步骤 0 — 建基线（必须先做）
用合法域名发一次，拿到**正常邮件**作为 diff 对照：
```
POST /en-ie/user/password/recovery HTTP/1.1
Host: <TARGET>
x-origin: https://<MAIN_DOMAIN>
x-tz: -60
Content-Type: application/json

{"email":"<SELF_MAILBOX>"}
```
期望 200 + `{"result":true}`。收信后确认：链接指向 `<MAIN_DOMAIN>/en-ie?restore=<UUID>`，且 HTML 中 `&` 已被编码为 `&amp;`（说明服务端**有**某种编码器，只是漏了 `<` / `"`）。

## 步骤 1 — 触发注入（找回密码，无需登录态）
```
POST /en-ie/user/password/recovery HTTP/1.1
Host: <TARGET>
x-origin: https://<OWN_DOMAIN>/"><svg>
x-tz: -60
Content-Type: application/json

{"email":"<SELF_MAILBOX>"}
```
期望 `200 {"result":true}`。**能返回 200 只说明头被接受，不代表注入成功，必须看邮件 HTML**。

## 步骤 2 — 触发注入（验证邮件，需 Bearer，覆盖第二个模板）
```
POST /en-ie/user/email/send HTTP/1.1
Host: <TARGET>
Authorization: Bearer <LOW_PRIV_JWT>
x-origin: https://<OWN_DOMAIN>/"><svg>
x-tz: -60
Content-Type: application/json

{"email":"<SELF_MAILBOX>"}
```
期望 `200 {"result":{"valid":true,"expire":<n>}}`。
关键点：两个模板（Password recovery / Verification）通常由不同代码路径生成，**必须分别验证**，只中一个也别下"全站"结论。

## 步骤 3 — 取信并判定（判据是本条的核心）
mail.tm 形态：
```
GET /messages HTTP/1.1
Host: api.mail.tm
Authorization: Bearer <MAILBOX_TOKEN>
Accept: application/json
```
再 `GET /messages/<mail_id>` 取 `html` 字段全文（或直接读 MIME 源码里的 `text/html` part）。

### 成立判据（三条同时满足）
1. **元素级渲染**：HTML 中 `<svg>` 是真实标签而非文本；实体计数 `<svg`=0（即不存在 `&lt;svg`）。用固定字符串统计即可：
   ```python
   html.count('<svg') > 0 and html.count('&lt;svg') == 0
   html.count('&quot;') == 0        # 双引号零编码
   ```
2. **属性提前闭合**：链接的 `href="..."` 在注入的 `"` 处终结，`/en-ie?restore=<UUID>` 或 `/en-ie/?sign=<JWT>` 溢出到正文可见。追踪包装器（把跳转 URL 塞进 base64url JSON 的那种）可作强证据：解码内层 JSON 得到
   `{"href":"https://<OWN_DOMAIN>/","link_id":<n>}`
   —— 干净对照应是 `{"href":"https://<MAIN_DOMAIN>/en-ie?restore=..."}`。
3. **对照组干净**：`x-origin=https://<MAIN_DOMAIN>` 时两封邮件均无异常标签、链接完整。

### 转义完整性探针（强烈建议加做，用来定性"不完整"而非"完全没有"）
```
x-origin: https://<OWN_DOMAIN>/?a='b&e=f
```
看回信：`&` → `&amp;`（被编码）而 `'` 原样保留 → 说明用的是**只覆盖部分字符的编码器**（如仅做 URL/XML 实体的部分替换），缺 `<`、`"`。这决定了危害等级：双引号属性可破 ⇒ 可注入事件属性/闭合标签；只有 `&` 被编码 ⇒ 无法防御。

## 危害与组合面
- 单点看是"邮件 HTML 注入"，但邮件由**主域官方发件人**发出，落在受害者真实邮箱里，天然绕过"外链/仿冒域名"的警惕。
- 若同时存在"链接域完全可控"（x-origin 直接决定 href 的 host），两者叠加 ⇒ 攻击者可让一封**来自官方地址的事务邮件**整体渲染攻击者控制的 HTML：伪造登录表单、伪造"立即验证/立即提现"按钮、任意文案。
- 在资金类目标上，这一般用于**凭据钓鱼的入口**，本身不直接构成出款能力；评级 medium 合理。

## 失败时的常见原因（按概率排序）
1. **头名不对**：目标可能用 `origin` / `referer` / `x-forwarded-host` / `x-site-domain` 之一；先对同一接口做头名差分（每个头单独注入一个无害标记如 `<x-canary>`，看哪个出现在邮件里）。
2. **值被白名单校验**：服务端只允许已知域名 → 注入值整段被丢弃或回落到默认域，此时邮件里看不到 `<OWN_DOMAIN>`。判据是"邮件中完全不出现注入串"，不是"接口报错"。
3. **只对 URL 做了 encodeURIComponent 之外的处理**：值被 URL 编码后进模板 ⇒ 看到 `%22` 而不是 `"`，属性未破，需换字符或换注入位（如 query 部分 `?q="><svg>`）。
4. **模板把域名放在文本节点而非属性里**：`<p>https://<host>/path</p>` 形式只能注入标签，不能破属性；仍然可 `<svg onload=...>`，但需目标邮箱客户端渲染 HTML（Gmail/Outlook 会过滤大部分事件属性，性价比低）。
5. **邮件客户端净化**：Gmail/Outlook 会剥 `<svg>`/事件属性。**必须用能取原始 HTML 的通道**（mail.tm API、自建 IMAP 取 MIME 原文）判定，不能看网页版渲染结果。
6. **频率限制**：短时间多封会被静默丢弃，表现为"接口 200 但收不到信"；pacing ≥ 4s，两封之间间隔 50s 以上。

## 证伪条件
若目标对 x-origin 值先做 HTML 实体化（`&lt;` / `&quot;` / `&amp;` 全量）或域名白名单校验后再写入模板 ⇒ 本条失效。

## 落盘产物建议
每封邮件保存完整 JSON（含 `html` + MIME 原文）并按 `mails_<clean|esc1|escapetest>.json` 命名，便于事后 diff 与二次复核。