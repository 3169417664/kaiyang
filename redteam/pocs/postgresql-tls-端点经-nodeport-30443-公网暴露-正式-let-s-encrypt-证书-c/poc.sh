# PostgreSQL TLS 端点经 NodePort 30443 公网暴露（正式证书泄露数据库对外域名）

## 前置条件
- `<IP>:30443/tcp` 公网可达（K8s NodePort 段）
- 零凭据即可完成 TLS 握手取证书
- **必须直连**：`curl --noproxy '*'` / `openssl s_client` 直连；平台代理对非标端口常 502 或 TLS EOF。用 UFW/安全组只放行平台出口时，也要确认 30443 在放行列表。

## 为什么容易漏
PostgreSQL 是「TLS 握手成功后立刻切到自己的 v3 协议」，不接受 HTTP。用浏览器、`curl https://`、nuclei/http 探针打，通常只看到 **超时** 或 **ALPN alert**，很容易被误判成「死端口/防火墙丢弃」。必须用 `openssl s_client` 做裸 TLS 握手取证书。

## 复现步骤

### 1) 全端口扫描定位
```bash
naabu -host <IP> -p - -rate 2000
# 命中 <IP>:30443
```

### 2) 明文 HTTP：应超时（排除 Web 服务）
```bash
curl -sS --noproxy '*' --max-time 8 http://<IP>:30443/version
```
期望：
```
curl: (28) Operation timed out after 8002 milliseconds with 0 bytes received
```

### 3) TLS 握手取证书（核心判据）
```bash
echo | timeout 12 openssl s_client -connect <IP>:30443 -servername x 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates
```
期望（本环境实测样例）：
```
subject=CN=<数据库对外域名>
issuer=C=US, O=Let's Encrypt, CN=YE2
notBefore=Oct 20 04:08:21 2026 GMT
notAfter =Jan 18 04:08:20 2027 GMT
```
关键判读：
- 证书为 **Let's Encrypt 正式签发**（非自签）⇒ 该数据库端点是对外提供服务的生产库，不是纯内网。
- `CN` 就是**数据库对外域名**，与 NodePort IP 组合即构成 `postgresql://<域名>:<port>` 的完整公网坐标。
- 自签证书（如 `CN=supabase-pg-rw`）则是另一条线索：说明是集群内 Service 证书经 NodePort 直曝，可读 SAN 里的 `-rw/-ro/-r` 内部 FQDN。

### 4) ALPN 拒绝 HTTP（PostgreSQL 直连 TLS 的典型特征）
```bash
curl -sS -k --noproxy '*' --max-time 10 https://<IP>:30443/version
```
期望：
```
curl: (35) TLS connect error: error:0A000460:SSL routines::tlsv1 alert no application protocol
```

### 5) 可选：协议级二次确认（本轮未执行，属 PostgreSQL 协议常识）
发 8 字节 SSLRequest `00 00 00 08 04 d2 16 2f`，服务端应回单字节 `S`（0x53）表示支持 TLS；再发 StartupMessage 应收到 AuthenticationRequest（SCRAM-SHA-256）或 ErrorResponse。此步仅在需要与「只回 TLS 的非 Postgres 服务」区分时使用。

## 判定标准（三态缺一不可）
| 观测 | 含义 |
|---|---|
| TLS 可握手并出证书 | 端口活着，是 TLS 服务 |
| `curl https` 报 `tlsv1 alert no application protocol` | 不是 HTTP 服务（ALPN 不含 h2/http1.1） |
| `curl http` 超时 / 0 字节 | 不解析明文 HTTP |
⇒ 组合即 PostgreSQL 直连 TLS 端点。证书 CN 提供数据库对外域名。

## 定级与下一步
- 无口令时按 **info-leak（low）** 记录：暴露的是「数据库对外坐标」而非可访问数据。
- 若已从其它面（配置泄露、部署控制台、源码）拿到该实例任一角色口令，直接 `PGSSLMODE=require psql "host=<证书CN> port=30443 user=<role> dbname=<db>" -c 'select version();'` 验证，命中即升级为 unauthorized/critical 并单独取证。
- 同宿主若还有另一条已实证可连的 PostgreSQL NodePort（如 30432），可交叉确认「同一 CNPG 集群的多个 Service 都被发布为 NodePort」，扩大口令复用落点。

## 常见失败原因
1. **只跑 HTTP 探针** → 超时/000，误判端口关闭（最常见，务必上 `openssl s_client`）。
2. **走代理** → TLS EOF / 502，假阴性；`--noproxy '*'` 并 unset `*_proxy`。
3. **openssl 未加 `-servername`** 或未加 `timeout`：握手挂住或拿不到证书。
4. **把 ALPN alert 当成「服务坏了」**：这恰恰是 Postgres 的正常表现。
5. **NodePort 重建后漂移**：旧端口失效，需重新全端口扫描。
6. **DNS/域名未解析到该 IP**：证书 CN 是域名，但连接目标要用 IP:Port 或确认 `--resolve`；证书仅用于确权。