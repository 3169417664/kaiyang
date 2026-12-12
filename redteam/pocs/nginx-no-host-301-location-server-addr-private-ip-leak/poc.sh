# nginx 无 Host / 默认 server 的 301 Location 回吐 server_addr 私网 IP

## 0. 一句话原理

nginx 在请求未匹配任何 server_name 时（无 Host 头、HTTP/1.0 裸请求、Host 不存在）落到
**默认 server / 兜底 server**。若该 server 块：

- 没写显式 `server_name`（或写了 `_`），且
- `server_name_in_redirect` 保持默认 `off`

那么对「目录型路径」补斜杠的 301 重定向，`Location` 会用 **server_addr（本机网卡地址）**
拼主机名，而不是对外域名。于是公网响应头里直接出现源站的私网地址。

这与「nginx 版本号经 default_server 泄露」是**同一个 301 分支的两种泄露**：
同一次探测可以同时读到 `Server: nginx/x.y.z (Ubuntu)` 和 `Location: http://<私网IP>/...`。

## 1. 前置条件

- 目标 80/443 公网可达，**零凭据**（无 Cookie / Token / 账号）
- 必须**直连源站**：`curl --noproxy '*'` 或 raw TCP；经 Cloudflare 等 CDN 时
  Location 会被改写为对外域名（本面关闭），但也顺带证明「源站配置问题被 CDN 掩盖」
- 请求用 **HTTP/1.0 且不带 Host 头**；curl 默认会自动补 `Host: <IP>`，
  用 curl 时必须显式清空（`-H 'Host:'`，新版 curl 支持），更稳的是 raw TCP

## 2. 复现步骤

```bash
IP=<TARGET_IP>; P=80

# ① 决定性请求：raw TCP + HTTP/1.0，不带 Host
printf 'GET /actuator HTTP/1.0\r\n\r\n' | \
  timeout 10 bash -c "exec 3<>/dev/tcp/$IP/$P; cat >&3; head -c 400 <&3"
#   期望：HTTP/1.1 301 / Content-Length: 178 / Location: http://<私网IP>/actuator/

# ② 换目录型路径复验（证明不是单一路径特例）
for p in /ui-preview/chat /ui-preview /assets /public /app /admin; do
  printf "GET $p HTTP/1.0\r\n\r\n" | \
    timeout 10 bash -c "exec 3<>/dev/tcp/$IP/$P; cat >&3; head -c 200 <&3" | grep -i '^Location'
  sleep 1
done

# ③ 机理对照：带任意 Host，看 Location 是否原样反射该 Host
curl -sS --noproxy '*' -m 10 -H 'Host: evil-probe.example' -D - -o /dev/null "http://$IP/actuator"
#   期望：Location: http://evil-probe.example/actuator/   ⇒ server_name_in_redirect off + 默认 server

# ④ 同族实例横向：对镜像/预发/其它源站 IP 各打一发，比对私网段
```

curl 等价写法（版本支持时）：

```bash
curl -sS --noproxy '*' --http1.0 -H 'Host:' -D - -o /dev/null "http://$IP/actuator"
```

443 旁路确认：

```bash
printf 'GET /actuator HTTP/1.0\r\n\r\n' | \
  timeout 15 openssl s_client -quiet -connect "$IP:443" -servername "<TARGET_DOMAIN>" 2>/dev/null | head -12
```

## 3. 判据（三条同时成立）

| # | 观察项 | 期望 |
|---|---|---|
| 1 | 无 Host 的 HTTP/1.0 目录请求 | `301` 且 `Location: http://<私网IP>/<path>/` |
| 2 | 该私网 IP 从未出现在自己的请求里 | 是（否则只是 Host 回显） |
| 3 | 带 `Host: evil-probe.example` | `Location` 原样反射该 Host（证明是默认 server + server_name_in_redirect off） |

补充判据：

- 换 3–5 个目录型路径全部命中 ⇒ 是全局行为，不是某个 location 的特例
- 对返回 `200` 的路径（无重定向，例如 `/uploads`）**不能**作为反证
- 多个实例给出**不同**的 `172.x` 私网地址 ⇒ 平台级配置问题 + 可推断子网归属/同 VPC 关系

## 4. 拿到私网 IP 之后做什么

- 这是**零成本的 SSRF / 横向目标标定**：地址本身不可从公网直连，但一旦拿到任意
  server-side request validation（SSRF）、容器内执行、或与目标同 VPC 的跳板，
  该私网 IP 就是第一跳
- 多实例比对（生产/镜像/预发）得到 `172.31.a.b` / `172.31.c.d` 差异 ⇒ 画出
  VPC 内网分段，判断哪些服务同子网、哪些需要跨子网
- 与同目标的其它信息面联动：后台 SPA 的运行时 config、健康检查端点、
  错误页里的内网主机名/端口，一起构成内网服务清单

## 5. 失败原因速查（都是假阴性）

| 现象 | 原因 | 处理 |
|---|---|---|
| `Location: http://<公网IP>/...` | 你发的是 curl 默认请求，curl 自动补了 `Host: <IP>` | 改用 raw TCP / `-H 'Host:'` / `--http1.0` |
| `Location: https://<对外域名>/...` | 请求经过了 Cloudflare/CDN，边缘改写了 Location | `--noproxy '*'` 直连源站 IP |
| 拿到的是 200 或 404，没有 301 | 路径不是目录型（或该 location 有 `try_files`/`alias` 差异） | 换 `/assets`、`/public`、`/admin` 这类目录名逐条试 |
| 带 Host 也不反射 | 该 server 块显式配了 `server_name` + `server_name_in_redirect on`，或 Location 用了 `$host` 变量 | 本面关闭，改走版本号/错误页等其它默认 server 特征 |
| 80 与 443 行为不同 | 只在一个端口上做了兜底 server | 两个端口各测一次，分别记录 |
| 301 被缓存 | 一般不会：CDN 侧常为 `cf-cache-status: DYNAMIC`，`age` 不增长 | 缓存投毒不可行，别在恶意 Host 上耗时间，直接按信息泄露定级 |

## 6. 定级与边界

- **low**：泄露的是私网地址，不是凭据，也不构成直达入口（公网无路由到 `172.31.0.0/16`）
- 不成立的升级路径：经 Cloudflare 时 301 未被边缘缓存（DYNAMIC / age 不增长）⇒
  **缓存投毒不可行**，不要写成 high
- 如实表述：`server_addr` 身份是「与请求行为一致的最合理解读」，若需绝对确证，
  可对照同主机其它端口/其它 vhost 给出的地址是否稳定一致

## 7. 关联条目

- 同源触发的版本号泄露：`nginx-server-header-version-leak-malformed-host-301-branch`
  （同一次默认 server 301 探测可同时读出 `Server: nginx/x.y.z (Ubuntu)`）