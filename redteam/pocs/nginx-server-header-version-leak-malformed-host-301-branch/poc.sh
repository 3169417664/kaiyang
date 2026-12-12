# nginx 版本号经 default_server 泄漏（server_tokens off 只对具体 vhost 生效；CDN 覆盖 Server 头也能从响应体读）

> **三实例族**：① zai123.com（1.24.0，443 catch-all 畸形 Host）；② dexterbot.shop（1.18.0，80 默认站 + 错误页页脚 + 400 分支）；③ **crownixbet.com（1.18.0，Cloudflare 前置，Server 头被改写但 80 端口 301 跳转页正文仍带版本）——本条最重要的补充：CDN 覆盖 Server 头不等于手法失效。**

## 0. 一句话原理

nginx 的 `server_tokens off;` 通常只写在**具体业务 vhost** 里，而 catch-all /
`default_server`（443 兜底 server、80 默认站、做 80→443 跳转的 server 块）没有继承，
仍是编译默认值。于是：

- 正常 Host → 命中业务 vhost → 200，`Server: nginx`（已去版本）
- 畸形 Host / 无 Host / 80 默认站 / 错误页 → 落到默认 server → 301/200/404，
  `Server: nginx/x.y.z (Ubuntu)`（带完整版本 + 发行版）

所以「根路径看不到版本」**不等于**「整机看不到版本」，必须专门去踩默认 server。

**当目标是 Cloudflare 前置站时**：响应头 `Server` 会被统一改写为 `cloudflare`，
但源站 nginx 生成的 301/4xx **响应体页脚**未被清洗，仍回
`<hr><center>nginx/x.y.z (Ubuntu)</center>` —— 此时判据从「读头」改为「读体」。

## 1. 前置条件

- 目标 443（或 80）公网可达，**零凭据**，无需任何认证
- 本机 curl 必须 `--noproxy '*'` 直连（走平台 mitm/本地代理会改写 Server 头，直接得到假阴性）
- 有 CDN/WAF 时不要放弃：改看**响应体**（见第 8 节）

## 2. 复现步骤

```bash
T=https://<TARGET>          # 或 http://<TARGET>
IP=<ORIGIN_IP>              # 可选：--resolve 固定源站，避免 DNS 漂到 CDN

# ① 基线：正常 Host —— 记录是否已去版本（后面判定的对照）
curl -sS -k --noproxy '*' -m 15 -D - -o /dev/null "$T/"

# ② 主判据 A：畸形 Host，强制落到 default/catch-all server
curl -sS -k --noproxy '*' -m 15 -H 'Host: bad_host_!!' -D - -o /dev/null "$T/"

# ③ 主判据 B：HTTP/1.0 不带 Host，裸 TLS 发送（排除 curl 客户端补 Host 的干扰）
printf 'GET / HTTP/1.0\r\n\r\n' | \
  timeout 20 openssl s_client -quiet -connect "$IP:443" -servername "<TARGET_DOMAIN>" 2>/dev/null | head -12

# ④ 80 默认站：Host 用 localhost/不存在名，落到 default_server
curl -sS -k --noproxy '*' -m 15 --resolve localhost:80:"$IP" -D - http://localhost/

# ⑤ 错误页页脚：与路径无关，同一个 server 块回显版本
curl -sS -k --noproxy '*' --resolve localhost:80:"$IP" http://localhost/nginx_status | grep -o 'nginx/[0-9.]*'
```

固定源站版本（推荐，避免解析到 CDN）：

```bash
curl -sS -k --noproxy '*' --resolve <TARGET_DOMAIN>:443:<ORIGIN_IP> \
     -H 'Host: bad_host_!!' -D - -o /dev/null "https://<TARGET_DOMAIN>/"
```

## 3. 判据（至少一组对照成立）

| # | 观察项 | 期望 |
|---|---|---|
| 1 | 正常 Host 的响应 | `200` 且 `Server: nginx`（**无版本**） |
| 2 | 畸形 Host 的响应 | `301` 且 `Server: nginx/x.y.z (Ubuntu)`（**带版本**） |
| 3 | 无 Host 裸 TLS 的响应 | 同样 301 + 带版本（与 ② 互证） |
| 4 | 301 的 `Location` | 通常回跳 `https://<真实域名>/`，作为「跳转 server 块」旁证 |
| 5 | 80 默认站 | `200` + 带版本；常同时是 612B 的出厂 `<title>Welcome to nginx!</title>` |
| 6 | 错误页页脚 | `<center>nginx/x.y.z (Ubuntu)</center>`，路径无关 |
| 7 | 畸形 Host 变体（如尾点 `domain..`） | 400 响应头同样带版本 |
| 8 | **CDN 前置：Server 头被改写** | 改看 80 端口 301 的**响应体**：`<hr><center>nginx/x.y.z (Ubuntu)</center>` |

只满足其中一条也可判定，但至少要有「业务 vhost 无版本 vs 默认 server 带版本」的对照，
否则可能只是 CDN 统一改写或全局 `server_tokens off`。

## 4. 拿到版本之后做什么

- 反代精确版本对齐：`nginx/1.24.0 (Ubuntu)` = Ubuntu 24.04 默认打包版；
  `nginx/1.18.0 (Ubuntu)` = Ubuntu 20.04 默认打包版。先查该版本是否有可用 n-day；
  本类目标实测**无对应高危 n-day**，价值主要在资产画像与「同源同构建舰队」归并
- 顺手一起收的指纹：`X-Powered-By`、`Set-Cookie` 前缀、`Strict-Transport-Security`、
  TLS 证书 SAN（同一 IP 上的其它 vhost）
- 版本 + `server_tokens` 漏配这一现象本身，说明**该机器 vhost 是逐个手工配的**，
  常有「主站加固、旁站/默认站没加固」的惯性 → 值得顺着同 IP 的其它 vhost / 默认站继续摸
  （例如默认站是否暴露 stub_status、phpMyAdmin、50x 页等）

## 5. 失败原因速查（都是假阴性）

| 现象 | 原因 | 处理 |
|---|---|---|
| 两种方式都只得 `Server: nginx` | 全局 `server_tokens off;` 写在 `http{}` 层，默认 server 也生效 | 真没有，放弃该点 |
| 两种方式都只见 `Server: cloudflare` / 别的值 | CDN/WAF 覆盖了 Server 头 | ① 用 `--resolve` 打源站 IP；② **改看响应体页脚**（见第 8 节） |
| ② 有效 ③ 无效 | 前置 LB 不接受 HTTP/1.0 或无 Host 请求 | 只用 ② 作判据，并换 `Host: <随机不存在域名>` 复验 |
| 拿到的是跳转到别的域 | 默认 server 是「域名归一化跳转」专用块 | 正常，版本仍算数；顺带记录跳转目标 |
| `curl` 返回 000 / TLS EOF | 走了本地/平台代理 | 加 `--noproxy '*'`，或改用 `openssl s_client` 裸连 |
| `--resolve` 后拿到的还是 CDN 内容 | URL 里漏了端口（`--resolve` 的端口与 URL 端口不一致会静默逃逸到真实 DNS） | HTTP 用 `http://host:80/`、HTTPS 用 `https://host:443/`，端口显式写全 |

## 6. 影响与定级

- **low**：只泄漏反代精确版本，不构成任何认证绕过或代码执行；三实例版本本身无对应高危 n-day
- 真实价值：① 版本画像/同构建舰队归并；② 反向证明「server_tokens 只在部分 vhost 关闭」，
  为后续找未加固旁站（默认站、stub_status、phpMyAdmin）提供线索；③ 80 默认站直接吐出厂欢迎页
  说明该 server 块完全未收敛，是配置管理缺口的直接证据
- 操作纪律：全程仅少量只读 GET，无扫描、无并发、无 DoS

## 7. 第二实例：80 默认站 + 错误页页脚也泄露（nginx 1.18.0 Ubuntu）

目标：`dexterbot.shop` 源站 `47.239.17.37`，2026-11-11 14:05–14:22 GMT，curl 8.18.0
（`--resolve` 钉 IP + `--noproxy '*'`），74 次 vhost 枚举 + 3 轮复测，9 条响应一致。

| 探测 | 结果 |
|---|---|
| `GET https://dexterbot.shop/`（业务 Host，443） | 200，`server: nginx`（无版本，基线） |
| `GET https://admin.dexterbot.shop/`（不存在 Host，443 catch-all） | 301，`server: nginx/1.18.0 (Ubuntu)`，`location: https://dexterbot.shop/`，178B |
| `GET http://<IP>/` + `Host: localhost`（80 默认站） | 200，`Server: nginx/1.18.0 (Ubuntu)`，612B，`<title>Welcome to nginx!</title>` |
| `GET http://dexterbot.shop/`（80，业务 Host） | 301，`Server: nginx/1.18.0 (Ubuntu)`，`Location: https://dexterbot.shop/` |
| `GET http://<IP>/nginx_status` + `Host: localhost` | 404，页脚 `<hr><center>nginx/1.18.0 (Ubuntu)</center>` |
| `Host: dexterbot.shop..`（尾点畸形） | 80/443 双端 400，响应头同样 `nginx/1.18.0 (Ubuntu)` |

```bash
IP=<ORIGIN_IP>
# 80 默认站（Host 写个不存在/本机名，落到 default_server）
curl -sS -k --noproxy '*' --resolve localhost:80:$IP -D - -o /dev/null http://localhost/
# 错误页页脚
curl -sS -k --noproxy '*' --resolve localhost:80:$IP http://localhost/nginx_status | grep -o 'nginx/[0-9.]*'
# 443 catch-all（任意不存在的子域 Host）
curl -sS -k --noproxy '*' --resolve admin.<domain>:443:$IP -D - -o /dev/null https://admin.<domain>/
```

扩充判据：不必只盯 301 分支。只要业务 vhost 是 `Server: nginx`，而任一默认 server
（443 catch-all / 80 默认站 / 错误页页脚 / 400 分支）出现 `nginx/x.y.z (Ubuntu)`，
即可判定 `server_tokens off` 未覆盖 default_server。80 默认站同时吐 612B 出厂欢迎页，
说明该 server 块完全未收敛，值得顺带检查 stub_status / 50x.html / phpMyAdmin 等默认资源。

---

## 8. 第三实例：CDN（Cloudflare）覆盖 Server 头，版本从 301 响应体泄露

目标：`crownixbet.com` / `www.crownixbet.com`（Cloudflare 前置，源站 nginx/1.18.0 Ubuntu）
来源：task#240 / finding_id=3357（verified / confirmed / low），2026-11-12 21:11–21:20 UTC

### 这一族解决什么问题

前面第 1 节把「前面有 CDN 覆盖 Server 头」当作手法失效条件。**本实例推翻该假设的一半**：
头部确实被改写，但**正文没有被清洗**。

```http
GET http://crownixbet.com/cx1794probe HTTP/1.1

HTTP/1.1 301 Moved Permanently
Server: cloudflare
Location: https://crownixbet.com/cx1794probe
cf-cache-status: DYNAMIC
Content-Length: 178
```
```html
<html>
<head><title>301 Moved Permanently</title></head>
<body>
<center><h1>301 Moved Permanently</h1></center>
<hr><center>nginx/1.18.0 (Ubuntu)</center>
</body>
</html>
```

### 复现（三条命令）

```bash
H='<domain>'; UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# ① 80 端口任意不存在路径（落到做跳转的 server 块）
curl -sS --noproxy '*' -A "$UA" -D hdr80.txt "http://$H/cx$(date +%s)" -o body80.html \
     -w 'code=%{http_code} size=%{size_download}\n'
grep -iE '^(server|location|cf-cache-status):' hdr80.txt
grep -oE 'nginx/[0-9.]+ \([A-Za-z]+\)' body80.html      # 主判据

# ② 第二 host（www）复验
curl -sS --noproxy '*' -A "$UA" "http://www.$H/cx$(date +%s)" | grep -oE 'nginx/[0-9.]+ \([A-Za-z]+\)'

# ③ 阴性对照：HTTPS 同路径应为应用页/应用 404，无版本号
curl -sS --noproxy '*' -A "$UA" "https://$H/cx$(date +%s)" -o body443.html -w 'https=%{http_code} size=%{size_download}\n'
grep -c 'nginx/' body443.html      # 期望 0
```

### 本实例实测矩阵

| 探测 | 结果 |
|---|---|
| `GET http://<apex>/cx1794probe` | 301 / `Server: cloudflare` / 178B / `nginx/1.18.0 (Ubuntu)` |
| `GET http://www.<apex>/cx1794probe` | 301 / 178B / 同签名 |
| `GET https://<apex>/cx1794probe`（对照） | 200 / 1849B 品牌 404 页，**无**版本号 |
| `--resolve` 到另一 CF 边缘 IP（104.21.69.99 / 172.67.206.252） | 同签名（排除单节点缓存伪影） |
| `POST http://<apex>/api/v1/auth/login` | 同样返回该 178B 页（不因方法/路径变化） |
| 3 轮 × {apex, www} | 6/6 一致 |

### 判据（与前面几族的区别）

1. 响应头 `Server: cloudflare`（或其它 CDN 值），但**正文**出现 `nginx/x.y.z (Ubuntu)`；
2. **正文不含 `cloudflare` 字样** —— 这是关键：CF 自己生成的错误/跳转页格式是
   `<hr><center>cloudflare</center>`；出现 `<center>nginx/…</center>` 说明该体来自源站，
   CF 只透传/缓存了响应头并改写 `Server`；
3. HTTPS 侧同路径是应用自己的页面/404，无版本号（证明泄露面仅在 80 跳转/默认 server 块）。

### 这一族的额外情报价值

- 证明源站是**常规 LEMP 主机**（不是 CF Pages / Workers 纯静态托管）；
- 与「应用经 127.0.0.1 回环 / 真实出网 IP」类事实联动，可辅助定位真实源站；
- `server_tokens` 未覆盖默认/跳转 server 块 ⇒ 该机 vhost 逐个手工配，值得顺默认站继续摸
  （stub_status、phpMyAdmin、50x 页）。

### 失败原因（本族特有）

| 现象 | 原因 |
|---|---|
| 正文只有 `nginx`，无版本 | 该 server 块开了 `server_tokens off` |
| 正文出现 `cloudflare` | 那是 CF 自己生成的页，源站根本没回 |
| 只取到缓存体（旧版本号/无版本） | 用不存在路径 + 随机 query，并看 `cf-cache-status` |
| 000 / TLS EOF | 走了本地/平台代理，加 `--noproxy '*'` |