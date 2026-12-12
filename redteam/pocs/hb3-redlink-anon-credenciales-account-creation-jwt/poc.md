# HB3（RedLink Home Banking 3）匿名自助建号 → 立取 JWT

## 一句话
`POST /api/usuarios/autenticacion/credenciales` 无认证、无验证码、无身份校验即可创建账号并拿到服务端分配的 `usuarioId`；同一凭据立刻在 `POST /api/usuarios/autenticacion/login` 换取 `Authorization: Bearer <HS512 JWT>`，角色 `ROLE_GUEST`、`activo=false` 也照样签发。

**关键增量（区别于普通注册口）**：该端点**独立于 reCAPTCHA v3 分数闸**。同一出口、同一时间，SPA 注册第一步 `POST /api/usuarios/autenticacion/cliente`（body 带 SPA 自取的真实 enterprise token）被 `400 USR_SCORE_CONFLIC_RECAPTCHA` 拒绝，而 `/credenciales` 传空 captcha 直接 200。因此 UI 上的分数闸（阈值 0.5）挡不住批量建号与令牌签发。

## 前置条件
- 目标 hb3 API 公网可达（本文实测 `https://hb3.redlink.com.ar`，租户 `X-Fiid: 0903` = Banco Masventas / bancomasventas）。
- 出口建议阿根廷 IP（住宅优先）；非 AR 出口容易被风控（表现为 TLS EOF / 非标准 JSON）。
- 无需 Cookie / Token / 账号 / 验证码。以下头必须齐（网关只校验**存在性**，不校验真实性）：
  - `X-Fiid: <租户 fiid，实测 0903>`
  - `X-Channel-Id: HB3DE`
  - `X-App-Version: 1.0.18`（实测 `0.2.2` 亦可）
  - `X-Device-Fingerprint: <任意 32 位 hex>`
  - `X-Request-Id: <uuid4>`
  - `X-Timestamp: <当前 epoch 毫秒>`
- 用户名规则：6–15 位，至少含小写字母 + 数字（不合规时服务端会直接回可用建议名）。
- 口令规则由服务端配置化下发：`GET /api/usuarios/config` 的 `passwordLong = {"min":8,"max":10}`，需含大小写 + 数字 + 特殊字符。**11–12 位会被拒**（`400 USR_PASS006_ERROR_CONTRASEÑA_REQUISITOS`），不要误判成端点在拦。

## 1) 匿名创建账号

```http
POST /api/usuarios/autenticacion/credenciales HTTP/1.1
Host: hb3.redlink.com.ar
Content-Type: application/json; charset=UTF-8
X-Os: Windows
X-Os-Version: 10
X-Browser: Chrome
X-Fiid: 0903
X-Channel-Id: HB3DE
X-App-Version: 1.0.18
X-Device-Fingerprint: <32位hex>
X-Tracking-Id: hb-auth-login
X-Request-Id: <uuid4>
X-Timestamp: <epoch毫秒>
Origin: https://hb3.redlink.com.ar
Referer: https://hb3.redlink.com.ar/bancomasventas/hb/auth/login

{"nombreUsuario":"<用户名>","clave":"<口令>","idTributario":"","captcha":"","recaptchaAction":""}
```

```http
HTTP/1.1 200
Content-Type: application/json; charset=UTF-8

{"usuarioId":"4077663"}
```

关键点：`captcha` 与 `recaptchaAction` 传空串即通过，`idTributario` 无需填写；`usuarioId` 由服务端分配，不可客户端控制。

## 2) 立刻登录换令牌

```http
POST /api/usuarios/autenticacion/login HTTP/1.1
Host: hb3.redlink.com.ar
Content-Type: application/json; charset=UTF-8
（同上全套设备头）

{"nombreUsuario":"<用户名>","clave":"<口令>","recaptchaAction":"","token":""}
```

```http
HTTP/1.1 200
Authorization: Bearer eyJ0eXAiOiJIQiIsImFsZyI6IkhTNTEyIn0.<...>.<...>

{"nombreUsuario":"<用户名>","usuarioId":"4077663","activo":false,"debeMigrar":false,"email":null,"cel":null,"cuit":null}
```

JWT payload：`iss/aud=HB-BACKEND`、`sub=<usuarioId>`、`rol=["ROLE_GUEST"]`。

## 3) 反证：credenciales 与 reCAPTCHA v3 分数闸是两条独立面

```http
POST /api/usuarios/autenticacion/cliente HTTP/1.1
Host: hb3.redlink.com.ar
（同上设备头；body 带 SPA 自取的真实 enterprise token，约 1.15KB）

{"captcha":"0cAFcWeA5oH06m5u...","idTributario":"<11位CUIT>","recaptchaAction":"validateClient"}
```

```http
HTTP/1.1 400
{"code":"USR_SCORE_CONFLIC_RECAPTCHA","message":"El score obtenido es menor al configurado para la entidad.","visible":true}
```

同一出口下 `/cliente` 被分数闸拒绝、`/credenciales` 空 captcha 通过 → 证明 `/credenciales` 未接入分数校验，是可复用的绕闸面。

## 判据
- `200` + `{"usuarioId":"..."}` → 建号成功。
- `login` 返回 `200` 且响应头存在 `Authorization: Bearer` → 已是平台内已认证用户（`activo=false` 不影响令牌签发）。
- `400 {"code":"USR_PASS005_ERROR_USUARIO_REQUISITOS","sugerenciaUsuarios":["..."]}` → 用户名格式不合规/被占用，拿建议名重发。
- `400 {"code":"USR_PASS004_ERROR_REQUISITOS"}` → 凭据参数不符（如用户名过短）。
- `400 {"code":"USR_PASS006_ERROR_CONTRASEÑA_REQUISITOS"}` → 口令不符合 `passwordLong` 策略（改 8–10 位）。
- `409` → 用户名被占用，换名。
- `400 USR_SCORE_CONFLIC_RECAPTCHA`（仅在 `/cliente` 等分数闸端点出现）→ 不是本端点失败，说明你想错了入口。

## 失败时的常见原因
- **HTTP/2 下 POST 偶发 `TLS unexpected eof`**：curl 加 `--http1.1`；Python requests 默认 1.1，无此问题。
- **400 且无 JSON（HEAD_X-* / MS_GW-HEADERS_ERROR）**：缺设备头，补齐 6 个头。
- **持续 TLS EOF / 连接被断**：出口 IP 被风控，换阿根廷住宅出口；requests 设 `trust_env=False`，curl 加 `--noproxy '*'` 或 `-x socks5h://...`。
- **同出口限速**：每账号换 `X-Request-Id` / `X-Timestamp` / `X-Device-Fingerprint`，请求间隔数秒。

## Python 参考

```python
import secrets, time, uuid
import requests

BASE = "https://hb3.redlink.com.ar"
PROXIES = {"http": "socks5h://127.0.0.1:17890",
           "https": "socks5h://127.0.0.1:17890"}   # 阿根廷住宅出口
S = requests.Session()
S.trust_env = False

def hdr():
    return {
        "Content-Type": "application/json",
        "X-Os": "Windows", "X-Os-Version": "10", "X-Browser": "Chrome",
        "X-Fiid": "0903", "X-Channel-Id": "HB3DE", "X-App-Version": "1.0.18",
        "X-Device-Fingerprint": secrets.token_hex(16),
        "X-Tracking-Id": "hb-auth-login",
        "X-Request-Id": str(uuid.uuid4()),
        "X-Timestamp": str(int(time.time() * 1000)),
        "Origin": BASE, "Referer": BASE + "/",
    }

user = "zq" + secrets.token_hex(3)          # 6-15 位、含小写字母+数字
pw   = "<8-10 位强口令，含大小写/数字/符号>"

r = S.post(BASE + "/api/usuarios/autenticacion/credenciales",
           headers=hdr(), proxies=PROXIES, timeout=30,
           json={"nombreUsuario": user, "clave": pw, "idTributario": "",
                 "captcha": "", "recaptchaAction": ""})
print(r.status_code, r.text)                 # 200 {"usuarioId":"..."}

r = S.post(BASE + "/api/usuarios/autenticacion/login",
           headers=hdr(), proxies=PROXIES, timeout=30,
           json={"nombreUsuario": user, "clave": pw,
                 "recaptchaAction": "", "token": ""})
print(r.status_code, r.text)
jwt = r.headers.get("Authorization")
```

## 后续可怎么用
- 拿到 `ROLE_GUEST` JWT 后可打一批「只校验 JWT、不校验归属」的端点（IDOR、OTP 下发、SFA 配置读取等），见同库 hb3 相关条目（id=525 / 526 / 642 / 748）。
- 该令牌是已知明文的 HS512 样本，但签名密钥不可伪造（alg=none / 空密钥 / kid 注入均已证否），不要重复投入伪造方向。

## 相关条目（不要重复造）
- `hb3-redlink-banco-masventas-租户-自助注册-签发-hb-backend-令牌-迁移-按cu`（id=537）：以 login 端点做「注册/登录」并串起迁移/按 CUIL 激活流程；本条补齐专用注册端点 `/credenciales` 的完整请求、空 captcha 判据与错误码细节。
- id=581：headless 自动过 Enterprise reCAPTCHA 的对比路线（当确实需要过 `/cliente` 分数闸时才用；`/credenciales` 不需要）。