# Vaultwarden 非标端口公网明文 HTTP 暴露（无 TLS + 自助注册开放 + 版本指纹零凭据可读）

## 0. 适用面与前置

- 目标：**Vaultwarden**（Bitwarden 兼容的自托管密码管理器，服务端框架 **Rocket**），且直接监听在非标端口（本例 `4433/tcp`），前面没有 TLS 反代 / 没有 CDN。
- 前置：该端口公网可达；**零账号 / 零 Cookie / 零 Token**；全程只读 GET。
- 铁律：**必须 `curl --noproxy '*'` 直连**。走本机 mitm / 平台代理访问高位端口时常见 `CONNECT 502`、`TLS unexpected eof`、响应体被改写 —— 会得到「端口不通 / 无 TLS / 无此应用」的全阴性假结论。
- 串行 ≥1.5s，别并发（Rocket 对畸形请求直接断连，容易把并发噪声读成「服务挂了」）。

```bash
IP=<TARGET_IP>; PORT=<PORT>; H="http://$IP:$PORT"
C="curl -sS --noproxy '*' --max-time 12"
```

## 1. 先找到它：全端口连接扫描（本例的唯一发现来源）

非标端口不会出现在常规 80/443/常见端口清单里，必须跑一次全端口。用 asyncio 全连接扫描（不发业务字节，纯建连判定，对目标无副作用）：

```bash
# 参考实现：并发建连，记录 open / refused / filtered 三态
python3 fullscan.py        # 本例 1-65535，199s，stats={'open': 7, 'refused': 8, 'filtered': 65520}
# 输出（节选）：open = 22, 80, 443, 4433, 6379, 7080, 23224
```

判据：`refused` 说明主机在线且有 RST（可用于和 `filtered` 区分「端口关闭」与「被中间设备吞包」）；只有 `open` 才进入下一步。
注意：nmap 默认 top-ports 与「全 65535 但只探 1 次 + 短超时」都可能漏掉这种端口，长连接超时（3s 级）+ 串行复核更稳。

## 2. 认应用 + 读版本（一发定论）

```bash
$C "$H/api/version"
# 期望：HTTP/1.1 200 OK
#       content-type: application/json
#       正文 8 字节： "1.32.1"
```

```bash
$C "$H/api/config"
# 期望：200 / 473B（长度随版本略变），关键字段：
# {
#   "environment":{"api":"http://localhost/api","identity":"http://localhost/identity",
#                  "notifications":"http://localhost/notifications","sso":"","vault":"http://localhost"},
#   "featureStates":{"fido2-vault-credentials":true,...},
#   "gitHash":"040e2a7b",
#   "object":"config",
#   "server":{"name":"Vaultwarden","url":"https://github.com/dani-garcia/vaultwarden"},
#   "settings":{"disableUserRegistration":false},
#   "version":"2024.2.0"
# }
```

三个可复用判据：
1. `server.name == "Vaultwarden"` ⇒ 产品确权（不是 Bitwarden 官方，也不是别的东西）。
2. `version` / `gitHash` ⇒ 精确指纹。`gitHash` 可直接拿去 GitHub API 比对上游 commit 日期，推算部署时间窗。
3. `settings.disableUserRegistration` ⇒ **`false` 即自助注册开放**，任何互联网用户可零成本在本实例建立合法账号。

前端面复核（可选，用于排除「反代到别处」的假阳性）：

```bash
$C -D - "$H/" -o root.html
# 期望：200 / 1.2KB 级 HTML，server: Rocket
#       <html class="theme_light"><title page-title>Vaultwarden Web</title>
#       <img class="mb-4 logo logo-themed" alt="Vaultwarden"/>
#       /vw_static/vaultwarden-icon.png
```

## 3. 核心判据：同端口不提供 TLS（三证据，缺一不可）

单看一条都不可靠，必须三条同时成立：

```bash
# (a) curl 走 https —— 期望协议层硬拒绝
curl -sS -k --noproxy '*' "https://$IP:$PORT/"
# curl: (35) TLS connect error: error:0A00010B:SSL routines::wrong version number

# (b) openssl 看握手细节 —— 期望没有证书、record layer failure
openssl s_client -connect $IP:$PORT -servername <已知域名，可省> </dev/null 2>&1 | head -30
# SSL handshake has read 5 bytes and written 1557 bytes
# ---
# no peer certificate available
# ---
# New, (NONE), Cipher is (NONE)     ← 握手未完成
# 报错行：tls_get_more_records:packet length too long / record layer failure

# (c) 同一端口走明文 —— 期望正常 200，拿到同一份 Vaultwarden 前端
$C -o /dev/null -w '%{http_code} %{size_download}\n' "$H/"
# 200 1236
```

**为什么必须三条**：
- 只有 (a) 时，无法排除「中间设备拦截/劫持 TLS」，也无法排除「端口其实开着但被 WAF 挡」；
- 只有 (c) 200 时，无法排除「明文口是另一个应用」；
- (a)(b) 失败 + (c) 在同端口返回**同一份 Vaultwarden 前端** ⇒ 该服务本身不提供 TLS，而不是链路问题。

补充：本例还验证了「该实例不按 Host 选路」—— `curl -H 'Host: zzz.invalid' $H/api/version` 仍 `200/8B`，说明以 IP 直达即可，无需猜 vhost。

## 4. 界定影响上限（不要夸大，这一步决定 severity）

```bash
# 管理面板是否启用
$C -D - "$H/admin"
# 期望：200 / 85B / content-type: text/plain
# The admin panel is disabled, please configure the 'ADMIN_TOKEN' variable to enable it
$C -o /dev/null -w '%{http_code}\n' "$H/admin/diagnostics"
# 期望：404（面板禁用时路由不存在）⇒ 排除「默认口令进管理后台」这条线

# 数据面仍需鉴权（证明不是「全开放」）
$C -o /dev/null -w '%{http_code}\n' "$H/api/sync"                # 401
$C -o /dev/null -w '%{http_code}\n' "$H/api/accounts/profile"   # 401
$C "$H/api/now"                                                 # 200  "2026-11-13T08:21:43.186396Z"（服务端时间，常规行为）
$C -o /dev/null -w '%{http_code} %{size_download}\n' "$H/robots.txt"  # 404 + Vaultwarden 自带 404 页（1.8KB 级）
```

结论边界：**没有**拿到任何既有用户会话或密码库数据；**没有**演示真实用户流量被抓包。因此按 medium 计——不按 high。

## 5. 影响判定依据（写报告可直接引用）

1. **机密性**：Bitwarden 协议下客户端向 `/identity/connect/token` 提交的是 `masterPasswordHash`（PBKDF2 派生、**口令等价物**）与全部密码库密文。明文 HTTP 下，同公网链路任一跳（上游交换机 / ISP / 同网段）的 on-path 观察者即可抓取并重放认证材料、离线验证口令。
2. **暴露面放大**：该主机是本任务已确认可绕过 CDN/WAF 的边缘源站；该端口完全不经 Cloudflare，因此任何边缘 WAF / 速率限制 / 机器人管理对这一面均不生效。
3. **开放注册**：`disableUserRegistration=false` ⇒ 任何互联网用户可零凭据建立合法账号，取得与内部用户同一实例上的身份（虽只能看到自己的库，但可观察实例行为、版本与后续可利用面）。
4. **未达 high 的理由（如实声明）**：未取得既有用户会话 / 密码库数据；未演示真实用户流量被抓包；未探测该实例是否为生产在用凭据库。

## 6. 证伪条件（出现任一即判本条错）

- 该端口任一 TLS 版本握手成功并返回同一 Vaultwarden 前端（说明有 TLS，只是配置/SNI 姿势问题）；
- `/api/config` 返回 `settings.disableUserRegistration=true`（说明注册面关闭，只剩版本指纹）；
- 明文 200 返回的不是 Vaultwarden 前端（说明同端口挂的是别的应用，产品确权失败）。

## 7. 一条未越界的线索（**不计入本 finding 成立依据**）

```bash
# 该路由真实注册且未要求 Bearer（若鉴权前置应为 401），形态与 CVE-2024-55225（影响 <1.32.5，本机 1.32.1 在区间内）的预认证 auth-request 绕过吻合
curl -sS --noproxy '*' -X POST -H 'Content-Type: application/json' -d '{}' "$H/api/auth-requests"
# HTTP/1.1 422 / 496B
# <p>The request was well-formed but was unable to be followed due to semantic errors.</p>

# 阴性对照：随便一条不存在的路由
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' "$H/api/zz-nonexistent"
# 404 102
```

**创建 auth-request 属于写入动作**，超出「只读暴露面取证」的边界，本次**没有执行**。复用时若授权允许，再对该 CVE 单独做利用验证；本条只把它当 clue，不要写成「已确认 CVE-2024-55225 可利用」。

## 8. 常见失败原因（踩过就懂）

| 现象 | 真实原因 | 处理 |
|---|---|---|
| `000` / `CONNECT 502` / `TLS unexpected eof` | 走了本机或平台 mitm 代理（高位端口常不被允许 CONNECT） | 一律 `--noproxy '*'`，并用 `%{remote_ip}` 确认打的是目标 IP |
| 只看到 `https://` 失败就判「端口没开」 | 高位端口只跑明文，TLS 失败恰恰是预期形态 | 必须补一条明文 `http://` 同端口对照 |
| `/api/version` 200 但 `/api/config` 很慢/超时 | Rocket 单发慢启动或并发被掐 | 串行 ≥1.5s，`--max-time 12` 重试一次 |
| 用 `/identity/accounts/prelogin` 判账号是否存在 | 该端点对存在/不存在邮箱返回**逐字节相同**的 KDF 参数（本例 `{"kdf":0,"kdfIterations":600000,"kdfMemory":null,"kdfParallelism":null}`） | 这不是 oracle，别写进报告；要枚举就走注册/邀请等真正有分叉的端点 |
| 看到 `/admin` 200 就以为「后台可访问」 | 面板禁用时也回 200，但正文是 85B 纯文本提示 | 以正文 + `/admin/diagnostics` 404 双判据定性 |

## 9. 横向复用清单（换目标只改两个变量）

```
IP / PORT
```
固定不变的部分：`/api/version`、`/api/config`、`/`、`/admin`、`/api/sync`、`/api/accounts/profile`、`/api/now`、`/api/auth-requests` 这 8 个端点集合；三条 TLS 判据；四条影响边界判据。
同类目标（任何自托管密码管理器 / 密钥库 / 会话凭据服务的高位端口）都可先套这套「明文 vs TLS 双态 + 配置开关读取 + 数据面 401 边界」，再决定要不要往利用推进。

## 10. 原始产物

本条的原始响应落盘（curl 头 + 体、openssl 输出、全端口扫描日志）：`/root/artex/data/tasks/243/i136316/`
关键文件：`vw_apiconfig.txt`（/api/config 完整头体）、`vw_admin.html`（85B）、`tls4433_raw.txt`（openssl 握手失败）、`vw_config_final.json`、`fullscan.log`。

## 11. 同主机交叉引用

同一 IP 另有其他端口的暴露面条目（Go 支付网关源站 / 明文旁路 / 边缘 WAF 绕过），与本条**不同端口、不同产品、不同判据**，打这台机器时两条一起看可以省掉重复的端口普查。检索：`kb_search q="源站 直连 明文旁路"`。