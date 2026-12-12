# Worldsys SOS /SeguridadUsuario/Login 弱口令应用账号直登运营后台

> 归类：weak-password（口令策略弱 + 库内口令可离线还原 → 垂直越权登录）
> 严重度：high（运营角色可登录，非仅服务账号）
> 目标形态：Windows + IIS + ASP.NET MVC，Worldsys SOS 一类金融运营系统，独立端口（本例 :88），资源版本串 `?v=26.2.2.1`
> 结论强度：**登录成功已实测确证**（拿到 JSON Ok:true + 认证 Cookie + 后台页面）；凭据来源为同目标的库表离线解码（见下方前置）

## 1. 原理与前提

Worldsys 系产品的安全用户表 `WS_SEGURIDAD.dbo.SEGUSUARIOSSISTEMA` 中口令以 `EncriptaNEPLA` 形式存储，可离线还原为明文（拿到 DB 只读通道或备份即可）。同时该登录页：

- **无验证码**，可直接脚本化提交；
- 口令策略仅“**不少于 3 位**”，服务账号实际使用 4 位纯数字口令；
- 登录接口是 JSON API（`X-Requested-With: XMLHttpRequest`），成功/失败语义清晰，便于小批量验证。

因此一旦拿到库表或配置里的口令材料，就能以真实应用账号进入运营后台，而不是只靠盲爆破。

**前置条件（全部满足）**

1. 内网可达应用端口（本例 `http://<HOST>:88/`）；
2. 有一个真实存在的账号名（业务账号或服务账号）；
3. 该账号可用的口令：来自 `SEGUSUARIOSSISTEMA` 的 `EncriptaNEPLA` 离线解码、配置/日志泄露、或少量定向弱口令（本环境实测存在 4 位纯数字、`MOnitor2` 形态的弱口令，值不记录）；
4. 无需验证码；但需要维持 `ASP.NET_SessionId` 与 `__RequestVerificationToken` 的配对。

## 2. 复现步骤

### 2.1 指纹：确认 88 端口就是 Worldsys SOS

```http
GET /SOS/ HTTP/1.1
Host: <HOST>:88

→ HTTP/1.1 302 Found
   Location: /SeguridadUsuario/Login
```

```http
GET /SeguridadUsuario/Login HTTP/1.1
Host: <HOST>:88

→ 200（约 17KB）
   Set-Cookie: ASP.NET_SessionId=...
   表单字段：usuario / contrasenia / dominio / __RequestVerificationToken（100+ 字符）
   页面无 captcha/图形码
   静态资源带 ?v=26.x.x.x（版本指纹）
```

判读：`/SOS/` 与 `/SeguridadUsuario/Login` 的组合 + `ASP.NET_SessionId` + `__RequestVerificationToken` 即可锁定 Worldsys SOS；`Server: Microsoft-IIS/7.5` 与资源版本串一并记录。

### 2.2 登录（一次 POST，同会话）

```http
POST /SeguridadUsuario/Login HTTP/1.1
Host: <HOST>:88
X-Requested-With: XMLHttpRequest
Content-Type: application/x-www-form-urlencoded
Cookie: ASP.NET_SessionId=<GET 登录页所得>; __RequestVerificationToken=<同一 token>

usuario=<ACCOUNT>&contrasenia=<PASSWORD>&dominio=&__RequestVerificationToken=<同一 token>
```

成功回显：

```json
{"Ok":true,"Mensaje":"","URL_PRINCIPAL":"/SOS/Principal/Index","IdiomaUserReset":false}
```

```http
Set-Cookie: .AspNet.ApplicationCookie=...
```

要点：`__RequestVerificationToken` 必须同时出现在 **Cookie 与表单体**里且与 `ASP.NET_SessionId` 同源，否则即使口令正确也会被当作校验失败——这是最常见假阴性来源。

### 2.3 验证权限面（拿到回显才算数）

```http
GET /SOS/Principal/Index HTTP/1.1
Host: <HOST>:88
Cookie: .AspNet.ApplicationCookie=...; ASP.NET_SessionId=...
```

实测：`200`，`Content-Length` 约 162 KB，菜单出现：

```
Tareas / Eventos / Clientes / Segmentaciones / Captura / Interfaces / Gestión / Parámetros / Agente
```

对应角色为 `GG_WS_MATRIZ + GG_WS_OPERADORE + GG_WS_PARAM` 一类运营全菜单。只有看到这类菜单（或具体业务数据）才能判定拿到权限，仅 `Ok:true` 只证明口令正确。

### 2.4 口令策略侧证：服务账号 4 位纯数字

服务账号（如 `WEB_SERVICE` 一类）用 4 位纯数字口令同样返回：

```json
{"Ok":true,"Mensaje":"","URL_PRINCIPAL":"/SeguridadUsuario/ChangePassword"}
```

`URL_PRINCIPAL` 指向强制改密页 = 口令被接受但因“必须改密 + 零权限”止步。这一条用来证明**口令策略过弱**（不少于 3 位），不要误当成接管。

## 3. 判据表

| 观察 | 结论 |
|---|---|
| 200 `{"Ok":true,...,"URL_PRINCIPAL":"/SOS/Principal/Index"}` + `.AspNet.ApplicationCookie` | 口令有效，账号可用 |
| 带 Cookie GET `/SOS/Principal/Index` 返回 200 且含 Tareas/Clientes/Captura/Parámetros 菜单 | 运营权限成立（可交付） |
| `Ok:true` 但 `URL_PRINCIPAL=/SeguridadUsuario/ChangePassword` | 口令命中但被强制改密/零权限，只作口令策略证据 |
| `Usuario o contraseña incorrecto.` | 账号不存在或口令错 |
| `Usuario no vigente o bien se encuentra vencido.` | 账号过期/停用，换账号 |
| `Su usuario no tiene permitido tener más de una sesión abierta simultáneamente` | **单会话门**：口令未判定，既非成功也非失败；换时段/找踢会话途径再验 |
| 302 回登录页且无 JSON | 缺 `X-Requested-With`、token 不匹配或会话已失效 |

## 4. 常见失败原因

- **token 与会话错配**：先 GET 再 POST，`ASP.NET_SessionId` 与表单 token 必须来自同一次 GET；复用旧 token 会一直失败。
- **没带 `X-Requested-With: XMLHttpRequest`**：服务端可能返回 HTML 302 而不是 JSON，导致无法判读。
- **把单会话提示当成功/失败**：该文案只说明“该账号已在线”，与口令正确性无关，必须单独标注为未判定。
- **只测服务账号就下结论**：服务账号常被强制改密 + 零权限，容易误判为“口令无效”。应优先测有业务角色的账号。
- **口令来源不可复现**：若口令是从库表解码得来，复现时需说明解码链路（读 `SEGUSUARIOSSISTEMA` → `EncriptaNEPLA` 离线还原），否则别人拿去只能盲试。
- **频率噪声**：同账号连续失败会引入锁定/多会话类响应；每账号 1 次、间隔 ≥1s。

## 5. 影响与后续

- 运营账号登录后可读客户、事件、任务、参数配置、接口配置与 Agente 管理面，属于业务数据面直接暴露；
- 参数/接口/Agente 页面通常还能进一步拿到下游系统地址与凭据线索，可继续横向；
- 口令策略仅“不少于 3 位”意味着同类账号大概率存在其他弱口令，适合按账号清单做**点对点单次**验证（不是盲爆）。