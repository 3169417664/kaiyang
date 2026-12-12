# hb3 /api/usuarios/autenticacion/login —— 匿名别名存在性/状态 oracle（无验证码）

## 一句话结论
同一路径、同一请求体、仅替换 `nombreUsuario`：不存在的别名固定返回
`USR_ACT016_ERROR_ALIAS` / 148B；存在的别名按账号状态分叉（`USR_ACT011_ERROR_PASS` / 127B 口令错、
`USR_ACT015_..._BLOQUEADOS` 已锁、`USR_MIG002_ERROR_BB24` 待重建）。各分支 `message`
文案逐字相同 → 无需任何认证即构成账号存在性 oracle；且该接口不强制验证码，
正确口令直接 200 返回用户档案。可把「CUIT→历史别名列表」清洗成「CUIT→当前有效用户名」。

## ⚠ 先读：码值会随头集/版本/租户漂移
| 上下文 | 「存在+错口令」 | 「不存在」 |
|---|---|---|
| X-Fiid:0903 + X-App-Version:1.0.18 + guest Bearer | `USR_ACT011_ERROR_PASS` / 127B | `USR_ACT016_ERROR_ALIAS` / 148B |
| 6 头最小集、无 X-App-Version（历史实测） | `USR_ACT014_ERROR_DE_CREDENCIALES` / 158B | `USR_ACT016_ERROR_ALIAS` / 148B |

两套头可能进入不同后端分支。**批量前必须各打 1 发正控/负控确认当前分叉**，
照抄 ACT014 判据在 0903+1.0.18 下会把全部有效别名判成“不存在”。
另：`ACT016` 也可能被账号锁定/风控降级复用，单发不足以定“不存在”，需结合 ACT015 语义与负控。

## 前置条件
- hb3（RedLink HB3）API 公网可达（本例 `https://hb3.redlink.com.ar`），租户由 `X-Fiid` 选择。
- 无需 Cookie / Authorization / 账号（带一个 guest JWT 也可复现同码）。
- 出口建议阿根廷 IP；非 AR 出口易被风控，回显不是标准 JSON 业务码。
- 必备头（缺任一头落网关壳，不是业务码，按**存在性校验**处理）：
  `X-Fiid: <租户id>`、`X-Channel-Id: HB3DE`、`X-App-Version: 1.0.18`、
  `X-Device-Fingerprint: <hex>`、`X-Request-Id: <uuid4>`、`X-Timestamp: <epoch_ms>`。
- body 字段名必须用移动端契约 `nombreUsuario`；用 `usuario` 会走另一分支返回 Oracle OHS 500 页。

## 请求基线
```http
POST /api/usuarios/autenticacion/login HTTP/1.1
Host: hb3.redlink.com.ar
X-Fiid: 0903
X-Channel-Id: HB3DE
X-App-Version: 1.0.18
X-Device-Fingerprint: 0123456789abcdef
X-Request-Id: 0d097582-4208-4a98-9deb-957a31b1ae18
X-Timestamp: <epoch_ms>
Authorization: Bearer <guest JWT>
Content-Type: application/json; charset=utf8

{"nombreUsuario":"<ALIAS>","clave":"x","token":"","recaptchaAction":""}
```

## 判据表
| 响应 | code / 体积 | 含义 |
|---|---|---|
| 401 | `USR_ACT011_ERROR_PASS` / 127B | **别名存在**，口令错 |
| 401 | `USR_ACT014_ERROR_DE_CREDENCIALES` / 158B | **别名存在**，口令错（历史最小头集分支） |
| 401 | `USR_ACT015_ERROR_DE_CREDENCIALES_INTENTOS_BLOQUEADOS` | **别名存在**，但已锁 |
| 401 | `USR_MIG002_ERROR_BB24` | **别名存在**，待重建/迁移态 |
| 401 | `USR_ACT016_ERROR_ALIAS` / 148B | **别名不存在**（或已锁/被风控降级，需交叉确认） |
| 200 | 档案 JSON（含 usuarioId / activo / ultimaConexion）+ `Authorization: Bearer …` | 凭据正确，直接拿 JWT |
| 401 | `USR_AUTH_ERROR` / 115B | 路由级阴性对照（错端点/尾斜杠），非 /login 业务分支 |
| 500 | Oracle OHS 页 | body 字段名写错（用了 `usuario`） |

所有 401 分支 message 均为：
`El usuario y/o contraseña no son correctos. Por favor, volvé a intentarlo nuevamente.`
—— 前端文案不泄露，只有 `code` 与响应字节数泄露。

## 最小可复现集（正控 / 负控 / 状态码）
1. 负控：`nombreUsuario` 填不存在的别名（如 `latitud24`）→ 401 / 148B / `USR_ACT016_ERROR_ALIAS`。
2. 正控：填真实历史别名（如 `jarsun12`、`elema90`）→ 401 / 127B / `USR_ACT011_ERROR_PASS`。
   长度与码值可与 ACT016 稳定区分。
3. 锁态：`hspolita888`、`sermed1270` → 401 / `USR_ACT015_..._BLOQUEADOS`（不会落 ACT016）。
4. 迁移态：`nico1683` → `USR_MIG002_ERROR_BB24`（139–180B 量级，仍独立于 ACT016）。

## 批量实测（24 发一次分类）
对 24 个候选别名串行各投 1 发（2.8s 完成，全部 401，无 403/429）：
- 5 个判为不存在（ACT016）；14 个判为有效存活（ACT011）；
- 2 个锁态（ACT015）；1 个迁移态（MIG002）→ 合计 19 个判为真实存活。
故该 oracle 可用于：**不爆破口令**地把已有别名列表清洗成“当前有效用户名”。
别名来源需另配 CUIT/别名 oracle（见互补条目）。

## 与既有条目的关系
- id=528（无验证码/口令 oracle）曾认为“真实与虚构用户逐字节相同、不可枚举”，本方法在特定头集下推翻：
  区别来自 6 头最小集 vs 完整浏览器头/X-App-Version 的不同后端分支，以及账号锁定态降级。
- id=750 为本条目的旧版判据（ACT014/158B）；本条补充 ACT011/ACT015/MIG002 变体与码值漂移说明。
- CUIT 存在性 oracle 与本接口组合，才能从“CUIT→历史别名”收敛到“CUIT→有效用户名”。

## 纪律 / 常见失败原因
- 限速：每变体 ≤1–2 次、串行、间隔 ≥0.1–2.5s；`cantIntentosErroneosPermitidosLogin=3`，
  同一别名最多试 2 个口令，别拿本接口跑字典（会锁真实客户）。
- 缺头 → 401 但不是 ACT 码（网关壳），补头再判。
- 非 AR 出口 → 风控页/非 JSON，换 AR 出口。
- 头名/字段名写错 → Oracle OHS 500 页，改回 `nombreUsuario`。
- 判定成立的最低证据：同一请求体只改 `nombreUsuario`，两个不同 code + 不同响应字节数 + 相同 message。