# 认证面图形码两步协议 + ddddocr 稳定识别（login / register / reset 三 purpose）

## 结论

认证面唯一的人机验证控制 = 320x112、5 位字母数字 PNG（字符集约 31 个），无噪点、无干扰线。
取图是两步协议（缺任一步都拿不到图）：

1. `HEAD /api/auth/captcha?purpose=<purpose>` → 200，响应头 `x-captcha-server-time`（服务端毫秒时钟）
   （附 `clock=<32hex>` 亦可，任意值即可）
2. `GET /api/auth/captcha?purpose=<purpose>&id=<x-captcha-server-time>_<32位hex随机>` → 200 `image/png` +
   `Set-Cookie: bebei_captcha_<purpose>_<sig>=<base64url(JSON)>; Path=/; Max-Age=180; Secure; HttpOnly; SameSite=lax`

`ddddocr`（实测 1.6.1）直接 `classification` 即出 5 位结果，且全部被服务端接受：

- **login 专有图 5/5**：hqwmq / a3r9q / zvuwm / dqsrb / 3a46h
- **register 专有图 4/4**：hsf29 / tt4qe / gvrx9 / frjqm

login 面累计 **14 次提交全部落在 `login_invalid`（14/14 码值被接受），0 次 `captcha_invalid`**。
防自动化控制实质失效，唯一残余防护是源 IP 粗粒度滑窗限速。

## 前置

- `pip install ddddocr`（实测 1.6.1）
- 必须直连：`curl --noproxy '*'` / `requests(trust_env=False)`；平台 mitm 代理对该域 TLS EOF，走代理会得到全阴性假结论
- 零账号、零 Cookie 起步
- 每轮必须重新取图：挑战 Cookie 一次性、180s 过期
- 提交时带 `Origin: https://<HOST>` 与 `Referer: https://<HOST>/login`（或 /register）
- 串行 ≥2s；同出口 IP 连续失败 6–8 次触发 `login_rate_limited`，需冷却
- 一个自控邮箱（仅 register 发码环需要；勿对他人邮箱发码）

## 复现 1：取图 + OCR

```python
import http.client, ddddocr

HOST = "<HOST>"
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
ocr = ddddocr.DdddOcr(show_ad=False)
jar = {}

def req(method, path, body=None, headers=None):
    h = {"Host": HOST, "User-Agent": UA, "Accept": "*/*"}
    if jar:
        h["Cookie"] = "; ".join(f"{k}={v}" for k, v in jar.items())
    if headers:
        h.update(headers)
    c = http.client.HTTPSConnection(HOST, 443, timeout=25)
    c.request(method, path, body=body, headers=h)
    r = c.getresponse()
    data = r.read()
    hd = {k.lower(): v for k, v in r.getheaders()}
    for sc in (r.headers.get_all("set-cookie") or []):
        name, val = sc.split(";")[0].split("=", 1)
        if val == "":
            jar.pop(name, None)          # 一次性消费：Max-Age=0 会清空
        else:
            jar[name] = val
    return r.status, hd, data

def get_captcha(purpose="login"):
    st, hd, _ = req("HEAD", f"/api/auth/captcha?purpose={purpose}")
    t = hd["x-captcha-server-time"]                     # 必须用服务端时钟，不能用本地时间
    st, hd, png = req("GET", f"/api/auth/captcha?purpose={purpose}&id={t}_{'a'*32}")
    assert png[:4] == b"\x89PNG", (st, hd)
    return ocr.classification(png)

print(get_captcha("login"))   # 期望输出 5 位字符
```

## 复现 2：login 提交（Server Action multipart 契约）

`$ACTION_ID_<hash>` 必须从 `/login` HTML 表单**现取**（随构建轮换，勿抄死值）。

```
POST /login HTTP/2
Host: <HOST>
Origin: https://<HOST>
Referer: https://<HOST>/login
Cookie: bebei_captcha_login_<sig>=<上一步挑战 Cookie>
Content-Type: multipart/form-data; boundary=----WebKitFormBoundaryXXXXXXXX

--boundary
Content-Disposition: form-data; name="$ACTION_ID_<hash>"

--boundary
Content-Disposition: form-data; name="agentCode"

hw
--boundary
Content-Disposition: form-data; name="agentDomainMode"

1
--boundary
Content-Disposition: form-data; name="login"

<用户名>
--boundary
Content-Disposition: form-data; name="password"

<口令>
--boundary
Content-Disposition: form-data; name="captcha"

<OCR 结果>
--boundary--
```

实测回显：`HTTP/2 303 See Other` + `location: /login?error=login_invalid` +
`set-cookie: bebei_captcha_login_<sig>=; Max-Age=0`（挑战被消费 ⇒ 码关已过，错在口令）。

可选字段 `rememberLogin=on`。全程无 JS 参与，纯脚本闭环（取图→OCR→提交→读 303 的 error 参数），单轮约 0.8–2.5s。

## 复现 3：register 面（同协议，另一 purpose）

```
POST /register
Content-Type: multipart/form-data; boundary=...

--b
Content-Disposition: form-data; name="$ACTION_ID_<hash>"

--b
Content-Disposition: form-data; name="name"

ProbeUser
--b
Content-Disposition: form-data; name="email"

<自控邮箱>
--b
Content-Disposition: form-data; name="captcha"

<OCR结果>
--b
Content-Disposition: form-data; name="emailCode"

--b
Content-Disposition: form-data; name="password"

<自设口令>
--b
Content-Disposition: form-data; name="intent"

sendCode
--b--
```

判据：303 + location 含 `message=auth_*`、无 `error=captcha_required`，挑战 Cookie 置空；再 GET 该 location 页面出现「验证码已发送，请查收邮箱后填写到注册表单」。

## 判据（缺一不可）

1. HEAD 必须回 `x-captcha-server-time`；没有该头 ⇒ 目标不是这套两步协议
2. GET 回 200 `image/png` 且带 `bebei_captcha_<purpose>_*` 挑战 Cookie
3. OCR 输出 5 位字符（本类图无噪点，正常一次命中；要统计命中率别只看一次）
4. **三态错误码分叉**（这是"码值真的被判定正确"的唯一硬判据）：
   - 正确 OCR 码 + 任意错误口令 → `303 /login?error=login_invalid`，且挑战 Cookie 被置 `Max-Age=0`（消费）
   - 错误码（如 `22222`）或空码 → `303 /login?error=captcha_invalid`
   - 正确码但丢弃挑战 Cookie → `303 /login?error=captcha_required`
   - 只要出现 `login_invalid` 这一支，就说明已过码关；只有 200/303 不能作为判据
5. register 面：`message=auth_*` + 页面「验证码已发送」文案 ⇒ 发码分支真实执行

## 残余防护与天花板

- **登录 action**：源 IP 滑窗失败限速，约 6–8 次失败/窗口 → `303 /login?error=login_rate_limited`；该分支**不消费**挑战 Cookie。
  判据：全新随机用户名 `qq_noexist_6d002c` 第 2 次即触发（此前同 IP 已填满窗口），`bebei` 则第 7 次触发
  ⇒ 是 IP/全局窗口，不是账号维度。
- **/api/auth/captcha**：源 IP 限速，GET 超限返回 `429 text/plain 25B "Captcha image unavailable"`，冷却约 60s 恢复；
  HEAD 不受限，可持续取服务器时钟。
- 结论：单出口 IP 的有效速率被压到约 6–8 次/窗口，但没有验证码层面的额外损失 —— 想加速只能换出口 IP。

## 已证否（避免误报）

- **用户名枚举不成立**：不存在用户 `nosuchuser_zz91@example.com` / `zz_noexist_9e21d8c8` / `qq_noexist_6d002c`
  与 `admin` / `root` / `bebei` 在同等条件下错误文案与状态码完全一致（均 `login_invalid`，`Set-Cookie` 2 条），无存在性差异。
- **本轮未获任何会话**：34 次定向弱凭据提交（admin/123456、admin123、Admin@123、bebei123、test/123456、
  root×3、bebei×6、+随机用户）全部阴性，所有响应中 `bebei_admin_session` 恒为 `=; Expires=Thu, 01 Jan 1970` 清除态。

## 与 same-target 其他条目的关系

同一挑战 Cookie 的 payload 是 base64url 明文 JSON，含 `authTenantKey` / `challengeId` / `codeDigest` /
`expiresAt` / `nonce` / `purpose`（仅 HMAC 完整性、无加密）。该面已单独成条
（`hwaitool-captcha-cookie-plaintext-codedigest-tenantkey`），本条只覆盖「OCR 过闸」，两者互补不重复。

## 常见失败原因

- 用 GET 代替 HEAD 取时间 → 拿不到 `x-captcha-server-time`，id 前缀拼错 → 400 / 无图
- id 前缀用本地时间 → 服务端拒绝（必须用服务端时钟）
- 取图与提交不用同一个 Cookie 罐 → 挑战对不上 → `captcha_required`
- 一次挑战重复提交 → 已被消费，必须重新取图
- `$ACTION_ID_<hash>` 未从 `/login`（或 `/register`）表单现取（写死旧值）→ 提交失败
- 只看 HTTP 200/201 就当成功 → 必须看 303 的 `error` / `message` 参数
- 漏 `Origin` / `Referer` → 软同源校验拒绝
- 走平台 mitm 代理 → TLS EOF / 全阴性假结论
- 同一 IP 猛打 → 先撞 `login_rate_limited` / captcha 429，把"码不对"误判成"过不去"

## 边界

- 已实测：login 面 5/5 识别 + 14/14 服务端接受 + 完整提交闭环 + 三态对照 + 限速天花板；register 面 4/4 + 触发真实发码
- 未做：批量建号、口令强度验证（本轮 34 次弱凭据全阴）、重置链路实测