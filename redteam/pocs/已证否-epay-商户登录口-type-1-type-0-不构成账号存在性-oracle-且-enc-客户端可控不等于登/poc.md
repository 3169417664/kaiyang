# 已证否：epay 商户登录口账号枚举 + enc 旁路（pay.bei-bei.com 实测）

## 1. 账号存在性 oracle — 不成立

```
POST /user/ajax.php?act=login     （每发全新 PHPSESSID，现取 csrf_token）
type=1&user=<U>&pass=WrongPass843aa&enc=0&csrf_token=<32hex>
X-Requested-With: XMLHttpRequest / Referer: <H>/user/login.php / Origin: <H>
```

| user 值 | 响应 |
|---|---|
| zzq9x7k2v1 / qw8m3z1x7t（随机串） | 200 / 80B `{"code":-1,"msg":"用户名或密码不正确！"}` |
| 1000（已知真实商户 PID） | 200 / 80B 逐字相同 |
| 1001（已知真实商户 PID） | 200 / 80B 逐字相同 |
| 空 user+pass（对照） | 200 / 47B `{"code":-1,"msg":"请确保各项不能为空"}` |
| type=0&user=1000&pass=WrongKey9f3a（密钥维） | 200 / 80B 逐字相同 |

⇒ 三态响应字节完全一致，**无法区分账号是否存在**；type=1 与 type=0 两维文案也相同。
80B 是统一凭证比对失败文案（空参数走 47B 参数校验分支，可作负控）。
**结论：此站点登录口不能枚举商户账号；唯一的枚举候选是同族 findpwd 口（act=findpwd），需另测。**

## 2. enc 客户端可控 — 不等于旁路

- 登录页 JS：`enc_type='0'`，仅当 `JSEncrypt.encrypt(pass)` 成功才置 `'1'` ⇒ **enc 由客户端自报，服务端不强制**。
- 实测：同一错误口令分别以 `enc=0`（明文）与 `enc=1`（页面 RSA-2048 公钥 PKCS#1 加密，344B base64）提交 → 都是 200/80B 同一文案，无 Set-Cookie。
- 判定：RSA 只是传输层二次加密（站点本身已在 HTTPS/Cloudflare 下），服务端两条路径都进同一口令比对，**未产生未授权能力**。不要把"接受明文 enc=0"报成认证绕过。

## 3. 顺带确认的防护观察

- `captcha_open=0` 且页面无 `#captcha` 元素 ⇒ 登录口 **Geetest 前置未启用**；提交体不带任何 `geetest_*` 字段仍直达口令比对。
- 6~8 发登录 POST 全程无 429、无锁定、无验证码升级、无 Set-Cookie。
- 必须 `curl --noproxy '*'` 直连；走平台代理会改写响应（本类目标最常见假阴性来源）。

## 4. 复用建议

见到 epay 商户端要打登录时：
1. 先跑本文第 1 节三态基线（真实 PID + 随机串 + 空参对照），**先确认有没有 oracle**，再决定是否值得做口令喷洒——没有 oracle 就只能盲喷，性价比完全不同。
2. 别把 enc=0 明文可用当漏洞；要证明旁路必须拿到"不校验口令即下发 user_token / 跳 /user/index"的响应，本目标没有。
3. 枚举面转 `/user/findpwd.php` + `/user/ajax.php?act=findpwd`（同族已证二值可分），以及 `/api.php?act=query` 的 pid oracle。