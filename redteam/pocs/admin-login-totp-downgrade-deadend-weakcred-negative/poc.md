# admin 后台登录「弱凭据 + TOTP 降级」：实测判死（负面情报）

## 一句话结论
登录是**口令 + Turnstile + 强制 TOTP** 三关串联，且 `login-config` 在 20 次全形态请求下逐字节恒定 `mfaReady=true / mfaRequired=true`——**没有"未绑定 TOTP 则降级为单因子"的分支**。15 枚真实浏览器 Turnstile token 投递后，服务端只回过三类结果：`401 UNAUTHORIZED`（凭据错）、`429 TOO_MANY_REQUESTS`（账号锁，见关联条目）、执行侧 SSL 故障；**零 `TOTP_REQUIRED`、零 `TOTP_INVALID`、零 200、零 Set-Cookie**。⇒ 「猜口令直接拿会话」这条路径在该面上不存在，弱凭据方向应立即停。

> **诚实边界（必读）**：本轮没有取得任何会话、后台数据或 TOTP 分支响应，结论是**阴性/判死**，不是"口令已验证为强"。另外 `admin` 账号在测试早期就已被 username 维度锁定（429），因此大部分发次根本没走到口令校验——不要把 429 当"口令错误"的证据。

## 适用指纹
- 运营后台为 umi（或同类）SPA，chunk 名形如 `p__User__Login__index.<hash>.async.js`；管理 API 前缀 `/api/admin/*`。
- 登录前配置接口 `GET /api/admin/login-config` 零凭据返回 `mfaReady` / `mfaRequired` / `ready` / `required` / `turnstileSiteKey`。
- 登录端点 `POST /api/admin/login`，body 契约（从前端 chunk 提取）：
  ```json
  {"username":"...","password":"...","totpCode":"","turnstileToken":"...","deviceToken":"","trustDeviceDays":0}
  ```

## 前置条件
1. 需要**真实浏览器产出的 Turnstile token**（服务端 siteverify 校验，伪造/空 token 一律 `400 TURNSTILE_FAILED`）；token 复用窗口约 1–2 分钟，必须现取现投。
2. 需要能按节点固定的代理池（每条发次 pin 一个干净出口）；否则出口 IP 桶会污染判据（见关联的账号锁定条目）。
3. 零账号 / 零 Cookie；桌面 Chrome UA；串行 ≥2.2s；全程 `--noproxy '*'` 或显式代理绑定，禁止平台 mitm 代理（会统一出口并常见 TLS EOF）。
4. 严格授权边界：口令类只做极小样本（≤50 发 / ≤5 分钟），不跑字典、不并发。

## 复现步骤

### 0) 登录前策略：20 发全形态恒定（判"无降级分支"）
```bash
API=https://api.ailighthousehub.com; H=admin.ailighthousehub.com
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
for i in $(seq 1 20); do
  curl -sS -k --noproxy '*' -A "$UA" -w '%{http_code} %{size_download}\n' \
    "$API/api/admin/login-config" -o lc_$i.json
done
md5sum lc_*.json | awk '{print $1}' | sort -u
```
实测：20/20 全为 `200 / 135B`，md5 唯一值 `8d94b658bbf8ca22d348099ec5f58306`，
正文 `{"success":true,"data":{"mfaReady":true,"mfaRequired":true,"ready":true,"required":true,"turnstileSiteKey":"0x4AAAAA…"}}`。
**判据：全形态（带/不带 Cookie、带/不带伪造 token、换 Host/UA）响应字节完全一致 ⇒ 策略常量下发，不存在按用户/按请求切换的降级开关。**

### 1) 前端 chunk 契约核验（确认"理论上有 TOTP 分支"）
从 `https://admin.<平台域>/p__User__Login__index.<hash>.async.js` 中 grep 出登录调用与四个分支：
`TOTP_REQUIRED`（口令正确但需动态码）/ `TOTP_INVALID`（动态码错误）/ `UNAUTHORIZED`（凭据错）/ 200（签发会话 + Set-Cookie）。
判据：**前端有分支不代表服务端存在可达路径**，必须用真 token 实投验证。

### 2) 真 token 投递（核心判据）
用 Playwright + Chromium（Xvfb）打开 `https://admin.<平台域>/user/login`，等 Turnstile widget 自动通过后取 `cf-turnstile-response`（实测长度 773 字符，形如 `1.ErYBwI1r19Tr9L2qEp…`），再投：
```bash
curl -sS -k --noproxy '*' -A "$UA" \
  -H 'Content-Type: application/json' \
  -H 'Origin: https://admin.ailighthousehub.com' \
  -H 'Referer: https://admin.ailighthousehub.com/user/login' \
  -d '{"username":"admin","password":"<候选>","totpCode":"","turnstileToken":"<773字符真token>","deviceToken":"","trustDeviceDays":0}' \
  -D h.txt -w '\n%{http_code} %{size_download}\n' "$API/api/admin/login"
```
**注意必须逐发记录**：HTTP 码、响应字符数/字节数、`error.code`、`Retry-After`、`Set-Cookie`、token 长度。

### 3) 实测结果汇总（15 发真 token）
| 结果 | 次数 | 响应 | 含义 |
|---|---|---|---|
| `401 / 71字(89B)` `UNAUTHORIZED`「用户名或密码错误。」 | 7 | 逐字节相同 | 进到口令校验分支，口令错 |
| `429 / 82字(112B)` `TOO_MANY_REQUESTS`「登录尝试过于频繁，请稍后再试。」+ `Retry-After: 3388–3595` | 5 | 逐字节相同 | **账号锁**（详见关联条目），未到口令校验 |
| 执行侧 SSL 故障（`UNEXPECTED_EOF_WHILE_READING` / handshake timeout） | 3 | 无响应 | 隧道问题，**必须剔除，不能计入阴性** |
| `TOTP_REQUIRED` / `TOTP_INVALID` / `200` / `Set-Cookie` | **0** | — | 关键：TOTP 分支一次都没出现 |

干净节点正控（GW-18，出口 71.214.118.175，首发 `administrator` + 真 token）→ `401 / 71字 UNAUTHORIZED`：
证明"新出口 + 未锁账号"能稳定落到口令分支，因此上表的 401 是真实口令判读、429 是账号锁而非通道问题。

## 判据表（怎么读这些响应）
| 观察 | 结论 |
|---|---|
| login-config 20/20 md5 相同且 mfaReady/mfaRequired 均 true | 强制 TOTP，**无降级分支**，不要期待"口令对就发会话" |
| 401 UNAUTHORIZED 逐字节相同（对不存在账号与错口令一致） | 只有"口令错"语义，无账号存在性 oracle |
| 429 TOO_MANY_REQUESTS + Retry-After ≈3400–3600s | 账号维度锁定（username 键），不是口令错误 |
| 出现 `TOTP_REQUIRED` | 才是"口令正确 + 待动态码"——本轮 0 次；若出现则说明存在可继续的两段式面 |
| 出现误 `TOTP_INVALID` | 说明服务端先验口令后验动态码，同样以口令正确为前提 |
| 3 次 SSL 故障 | 隧道侧问题，必须排除在统计外 |

## 常见失败原因（踩坑表）
| 现象 | 原因 / 处置 |
|---|---|
| 大量 429，误当"口令被拒" | `admin` 已被 username 维度锁（≈50min），锁在 Turnstile **之前**判定；换账号（如 `administrator`）或等锁定过期才能拿到干净的 401 基线 |
| 一发就 400 `TURNSTILE_FAILED` | token 为空/伪造/超过 1–2 分钟有效期，或页面侧 siteverify 未通过；必须现取现投 |
| 真 token 也被 400 | 投递请求缺 `Origin`/`Referer`，或 token 与 sitekey 不匹配（多品牌多域各有 sitekey） |
| 全 000 / TLS EOF | 走了平台 mitm 代理；改 `--noproxy '*'` 或显式指定代理节点 |
| 以为"换出口就能重置" | 该站账号锁按 username 跨 IP 共享，换 IP 对 username 锁无效（详见关联条目） |
| 把 login-config 的 135B JSON 当"配置泄漏" | siteKey 是前端公钥，真正的价值只是**确定链路结构**（见 kb#27969） |

## 结论口径（写报告照这个措辞）
- 「登录强制 TOTP，且无降级分支」= login-config 恒 true + 前端有分支但服务端零 TOTP 响应。
- 「弱凭据方向在本面不成立」= 即便口令正确也必须再过 TOTP，不存在单因子会话签发路径；叠加无自助注册，无法自建账号验证口令强度。
- **不要**写成"已排除弱口令"——本轮从未获得有效口令正确判读。

## 关联条目
- kb#27969：同站 `/api/admin/login-config` 零鉴权策略披露（本条的事实基础之一）。
- kb#28149：同平台 agent/promoter 登录口弱凭据证伪（同源限流/无注册面结论）。
- kb#27897：同平台登录限流按出口 IP 记账的机制细节。
- 账号锁定机制见同任务另一条：`/api/admin/login` username 维度锁定在 Turnstile 之前判定。