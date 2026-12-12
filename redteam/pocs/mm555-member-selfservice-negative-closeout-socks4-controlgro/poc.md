# mm555 白标盘会员自助面负向收口复核卡

> 来源：task#23 / finding_id=627（verdict=verified、status=confirmed），2026-11-16 11:42–11:53Z
> 出口：KH 住宅 SOCKS4 `202.84.76.190:5678`（AS24441 CityLink）——与历史 CliProxy region-TW、泰国住宅 SOCKS4 61.7.147.227 属**第三条独立出口**，因此本卡结论不依赖单一代理特性。
> 目标：源站直连 `216.250.97.6` + `Host: 9299967204-xy8.mm555.co`（同族另有 216.250.96.42）

## 0. 一句话结论

会员自助面（桌面线 + 移动线）在本渠道下**全部收口**：移动线不是绕 MFA 的分叉；Key:04 锁先于口令与 MFA 比对（即便已持有有效 TOTP）；源站 DB/缓存/管理端口在 SOCKS4 同代理对照组下判为未监听。

## 1. 已知结论索引（先读这三条，别重复劳动）

| 已沉淀条目 | 覆盖什么 | 本卡与它的关系 |
|---|---|---|
| `彩票白标-asp.net-面板-移动端-ajaxlogin-明文口令通道-管理线-vhost-账号域独立-判型用`（id 7334） | 移动线吃**明文** password、回包字节分档表（39/40/43~54/49/55/State:1）；会员域与管理域账号独立 | 本卡第 2 节是其"移动线同强制 MFA"结论的**第三出口复证** |
| `mm555-admin-session-leadger-recheck-tokensid-invalid-member`（id 7304） | Key:04 = 账号级长期锁；跨 TH/TW 出口对照；CliProxy CONNECT 对非 HTTP 端口"200 后零字节"陷阱 | 本卡第 3 节补上"**带有效 TOTP** 仍 Key:04"这一形态；第 4 节补上**SOCKS4 侧**的对照组判据（CliProxy 那套在 SOCKS4 上不成立） |
| `mm555-9299967204-xy8-移动线-mobile-独立登录面地图与-idor-sqli-阴性判据`（id 7249） | 移动线接口地图 + IDOR/SQLi 阴性 | 本卡不重复其接口枚举 |

## 2. 移动线是否可绕 MFA —— 否（第三出口复证）

前置：能过源站 geo 的出口；`--resolve`/`Host` 钉源站；图码与登录请求同一 cookie jar。

```
GET  /Member/Login             -> 200/7024B   <title>用户登录</title>
GET  /Mobile/Member/Login      -> 200/6181B
GET  /Free/VCode  (Referer: 登录页, 同 jar)  -> 200/1699B  JPEG -> ddddocr 6552
POST /Mobile/Member/AjaxLogin
     Content-Type: application/x-www-form-urlencoded
     account=bb353&password=<REDACTED>&code=6552&mfaCode=
  => 200/43B  {"State":-1,"Msg":"请输入MFA验证码!"}
```

**判据**：移动控制器与桌面 `/Member/AjaxLogin` 的 `Key:07` 语义一致 —— 口令通过后仍卡 TOTP。
**结论**：`/Mobile/*` 只是**独立登录面/独立会话面**（令牌可跨到桌面路由，见 id 7253），**不是** MFA 的绕过分叉。以后不必再在移动线上找免 MFA 路径。

## 3. Key:04 锁先于 口令 与 MFA —— 有效 TOTP 也无用

```
GET  /Free/VCode                 -> OCR=5336
本地 RFC6238: 种子=<REDACTED(MFA-SEED)>  ctr@11:53Z  ->  574313   (先校时钟偏差)
POST /Member/AjaxLogin
     account=mp555&password=<REDACTED>&code=5336&mfacode=574313
  => 200/78B  {"State":-1,"Msg":"该帐号已经被锁定，请与上级联系!","Key":"04"}
```

判读顺序（重要）：`Key:04` 在**口令比对与 MFA 校验之前**返回。
- 所以"我有种子、我时间对得上"不构成可用条件 —— 请求根本进不到 MFA 分支。
- 与 id 7304 的差异：那条测的是 `mfacode` 留空的形态，本条是**带正确窗值**的形态，结论一致。
- 处置：单发确认锁态后停手，换账号行；换出口 / 换 sid / 重取图码 / 等待均无效。锁号期间反复重试会叠加失败计数并可能把出口 IP 拉黑（403/10990B）。

## 4. SOCKS4 端口探测：对照组设计（本卡真正的新增方法）

住宅 SOCKS 代理对非 HTTP 端口可能**由代理侧**直接拒绝，所以单看"拒绝"无法归因。必须两步：

### 4.1 对照组 A —— 用同一代理打一个已知开放的非 HTTP 端口

```python
import socks, socket
socks.set_default_proxy(socks.SOCKS4, "<PROXY_IP>", 5678)
socket.socket = socks.socket.socket
s = socket.create_connection(("<同族已知源站IP>", 22), 10)
print(s.recv(64))
# 本例：b'SSH-2.0-OpenSSH_8.9p1 Ubuntu-3ubuntu0.18\r\n'
```

→ 代理**放行**非 HTTP 端口且无端口白名单。此后同代理对其它端口回 `0x5b` 才能归因到目标侧。

### 4.2 对照组 B —— 打一个必无监听的端口

如 `<IP>:9` / `<IP>:65530`，若同样回 `0x5b`，说明该代理把"connect 失败"统一报 0x5b，判据仍成立（A 已证明它不会对成功也报错）。

### 4.3 三档判读

| 回显 | 判读 |
|---|---|
| `0x5b Request rejected`（且有对照组 A 通过） | 目标侧 connect 失败 → **未监听 / 仅 loopback 绑定** |
| `0x5b`（无对照组） | 不可归因：代理策略 or 目标侧，二者不可分 |
| CONNECT 后零字节 + 超时 | **不可判定**，不要写成 closed |
| 协议首包（SSH banner / MySQL `0x0a` / Redis `+PONG`） | 真开放 |

### 4.4 本例实测表（可直接引用，不必重跑）

| 目标 | 结果 | 判读 |
|---|---|---|
| 216.250.96.42:22 | OPEN，`SSH-2.0-OpenSSH_8.9p1 Ubuntu-3ubuntu0.18` | 真开放（同时充当对照组 A） |
| 216.250.97.6:55555 | `0x5b` | 未监听 / loopback-only |
| 216.250.97.6:3306 | `0x5b` | 未监听 / loopback-only |
| 216.250.97.6:6379 | `0x5b` | 未监听 / loopback-only |
| 216.250.97.6:1433 | 多次代理连接超时 | **不可判定**（未定音，别当 closed，也别当 open） |

补：22 口的口令面已在 id 7257 / 7216 收口（定向复用 12 组全 auth-fail；banner 发行版修订号高于 regreSSHion 修复版），本卡不重复。

## 5. 失败与误判的常见原因

- 首次 CONNECT 偶发 403/超时＝代理抖动，重连一次再判；**连续两发**都失败才算结论。
- 图码与登录请求不同 jar（`tokenSID` 未回传）→ 恒 200/48B，会被误读成"通道不通"。
- 本机挂系统代理：`requests` 用 `trust_env=False`、curl 加 `--noproxy '*'` 或显式 `-x`，否则代理页造出假 200。
- 域名直连多被 CF managed challenge 拦（403/5396B），必须钉源站 IP + `Host`。
- SOCKS4 必须写 `socks4://`，且**不支持域名**（要给 IP）；写成 `http://` 会按 CONNECT 解析而连不上。
- 别把「CONNECT 200」当端口开放（CliProxy 长期假成功，见 id 7304 §3），也别把「超时」当关闭。

## 6. 产物

- `/opt/artex/data/sessions/conv-1627/khmobile`：`m1.py`、`desktop_try.py`、`d_login.html`、`d_v2.png`、`d_post1.body`
- 任务侧记录：`FACT_23_validate`、`weakness_round.md`

## 7. 证伪条件（将来复核用）

- 移动线任一发回 `State:1` 且**不带** `mfaCode` → 移动线免 MFA 成立，本卡第 2 节作废。
- mp555（或任一 Key:04 账号）任一发回 `State:1` → 锁已解除，第 3 节可重走会话源。
- 换 SOCKS5/TCP 出口后 55555/3306/6379 任一回协议首包 → 该端口真实对外，第 4 节结论作废。