## 一句话
JansPay 租户门户 `/portal/api/forgot-password` 对**任意未注册邮箱**也匿名返回 200 与有效 `pwr_` 前缀 reset_token(600s)，属可批量滥用的「匿名发放 reset_token」接口；但**无法升级为账号接管**——verify 阶段服务端从未为该 token 生成 OTP（比对前即拒，OTP 不可枚举），token 本身也不能当会话。定级 low，记负性止损。

## 前置条件
- 能直连目标 HTTPS；代理/DNS 被 fake-ip 劫持时加 `--noproxy '*'`（或先 dns.google 解析真实 IP 再 `--resolve` 钉住）。
- 必须带普通浏览器 UA。
- `/portal/api/*` 有**分钟级限速**：连续请求会 429「Terlalu banyak request. Coba lagi dalam NNN detik」，实测提示约 196 秒 → 请求间隔 ≥16s，或失败后按提示等待。
- 无需任何 Cookie/Token/API-Key（全匿名）。

## 请求 / 命令
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
B=https://janspayment.com

# STEP1 匿名对不存在的邮箱要 reset_token（判无邮箱真实性校验）
curl -sS --noproxy '*' -A "$UA" -H 'Content-Type: application/json' \
  -d '{"email":"zz_q9x7none@example.com"}' $B/portal/api/forgot-password

# STEP2 verify：判 OTP 是否结构性可得
curl -sS --noproxy '*' -A "$UA" -H 'Content-Type: application/json' \
  -d '{"reset_token":"pwr_<STEP1 拿到的>","otp":"000000"}' $B/portal/api/forgot-password/verify

# STEP3 token 能否当会话
curl -sS --noproxy '*' -A "$UA" -H "Authorization: Bearer pwr_<...>" $B/portal/api/me

# STEP4 网关面是否验签前置（佐证无自助建单/查单面）
curl -sS --noproxy '*' -A "$UA" -H 'Authorization: Bearer test' -H 'Content-Type: application/json' \
  -d '{"payment_id":"pay_x"}' $B/gateaway/payment/check
```

## 实测回显（2026-11-09）
| 步骤 | 结果 |
|---|---|
| STEP1 | `200 {"success":true,"message":"Jika email terdaftar...","data":{"reset_token":"pwr_da30a7ba...","expires_in":600,"need_otp":true}}` |
| STEP2 | `400 {"success":false,"message":"Kode OTP tidak tersedia untuk permintaan ini.","data":null}`（otp 空 / "123456" / "000000" 同响应） |
| STEP3 | `401 {"success":false,"message":"Unauthorized: login penyewa dulu"}` |
| STEP4 | `401 {"success":false,"message":"Unauthorized: API key invalid (kirim via header Authorization: Bearer <API_KEY>)"}` |
| 限速 | `429 "Terlalu banyak request. Coba lagi dalam 196 detik"` |

## 判据（关键区分点）
- **reset_token 匿名发放成立**：STEP1 对未注册邮箱都返回 200 + `pwr_` token。严格实现应对不存在邮箱静默返回相同文案但**不应真签发可用 token**，更不该给出可被二次使用的 token；接口弱于应有的静默处理 → 仅暴露面/low。
- **接管成立的必要条件**：verify 返回的应是「Kode OTP salah」（OTP 错，说明可以枚举/比对），而不是「Kode OTP tidak tersedia」（服务端压根没生成 OTP，比对前就拒）。后者 = **结构性死路**，OTP 不可枚举，再爆破也无意义。
- 即便拿到 OTP 重置成功后，token 能否当会话是另一条判据：STEP3 打 `/portal/api/me` 必须 200 才算会话可用；这里 401 → reset_token 不能直接当 Bearer/Cookie。
- 网关 `/gateaway/*` 全端点 Bearer API Key 验签前置（STEP4 401 API key invalid），无匿名自助建单/查单面；出款/资金面不在这条链上（另见同域 admin 面、docs.js 硬编码 key 等条目）。

## 失败 / 常见原因
- 直接跑出 429：撞限速，不是接口没了；等提示秒数再跑，加请求间隔 ≥16s。
- 走本地代理出现 DNS 解析到 fake-ip / 连错节点：加 `--noproxy '*'` 直连。
- 不带浏览器 UA：可能被边缘直接 403/拦截，误判为接口不存在。
- 误把 STEP2「OTP tidak tersedia」当作「可爆破」：错。区分 `tersedia`(不存在) vs `salah`(错误)。
- 误把拿到 reset_token 当成接管：不成立，token 不能当会话、也不能升 OTP。

## 结论
仅暴露面与限速观测：匿名 reset_token 发放（无邮箱真实性校验）+ 分钟级限速偏松。**未构成账号接管，资金下发面与此链无关**，定级 low，记负性；不要在此链继续投入。