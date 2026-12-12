# FastAPI 工具站 POST /api/proxy-check：请求体 proxy 串直接当出站代理
# + 异常栈原样回显 ⇒ 内网端口/服务指纹探测 oracle（非预期 SSRF）

## 前置
- `http://<host>:8790` 明文可达（这类自研提链/代理检测工具常挂 8xxx 明文端口）
- 无需账号 / token / Cookie；`GET /openapi.json` 里该端点无 securitySchemes（全站无鉴权定义）
- 只读探测：不要提交真实上游账号口令；curl 一律 `--noproxy '*'`，串行 ≥1.2s

## Step 0 · 基线 + 接口契约

    H=http://<host>:8790
    curl -sS --noproxy '*' "$H/api/health"      # → 200 {"ok":true}
    curl -sS --noproxy '*' "$H/openapi.json"    # → 查 /api/proxy-check 的 body 结构与 securitySchemes

请求体关键字段：

    {"proxy":"http://<host>:<port>","request_engine":"auto|curl_cffi","expected_country":"DE"}

`proxy` 会被当作**出站 HTTP 代理**去连一串固定上游（ipinfo / ip-api 等），
每个上游失败时的原始异常栈都会被收进 `diagnostics[].error` 原样回显。

## Step 1 · 阴性对照（死端口）

    curl -sS --noproxy '*' -X POST "$H/api/proxy-check" -H 'Content-Type: application/json' \
      -d '{"proxy":"http://127.0.0.1:1","request_engine":"curl_cffi","expected_country":"DE"}'

    → {"ok":false,"engine":"curl_cffi","ipinfo_status":0,
       "error":"... curl: (7) Failed to connect to 127.0.0.1 port 1 after 0 ms:
                Could not connect to server ..."}

证明：服务端确实以我给的 proxy 串为代理发起连接，且失败语义可读。

## Step 2 · 内网探测（核心）

    curl -sS --noproxy '*' -X POST "$H/api/proxy-check" -H 'Content-Type: application/json' \
      -d '{"proxy":"http://172.17.0.1:8080","request_engine":"curl_cffi","expected_country":"DE"}'

被测宿主为 Docker 默认网桥网关（172.17.0.1 / 172.18.0.1）时的实测矩阵：

| 目标 | 回显 | 语义 |
|---|---|---|
| 172.17.0.1:8080 / 172.18.0.1:8080 | `curl: (56) CONNECT tunnel failed, response 502` | 端口开放，是真实 HTTP 反向代理（502 为网关错误），两发一致 |
| 172.17.0.1:80 / 172.18.0.1:80 | `response 308` | 端口开放，HTTP→HTTPS 跳转 |
| 172.17.0.1:22 | `curl: (1) Received HTTP/0.9 when not allowed` 及 `not enough values to unpack (expected 2, got 1)` | 端口开放，裸 TCP（SSH banner 被当 HTTP 解析） |
| 172.18.0.1:2375 | `[Errno 111] Connection refused` / `curl: (7) ... after 0 ms` | 端口关闭（RST） |
| 172.18.0.7:3306 / 172.18.0.5:6379 | `Connection timed out after 6001-6002 milliseconds`（6 个上游全同形） | **不可判定**，不得当开放证据 |
| mysql:3306 / redis:6379 | `curl: (5) Could not resolve proxy: mysql` | 容器内 DNS 解析失败（可试服务名） |

⇒ 一个零凭据端点即可区分「端口开放且有服务应答 / 端口关闭 / 不可达 / 服务名可解析」，
并把内网主机与端口拓扑、服务类型（HTTP 反代、跳转、SSH）泄露给外部调用者。

## 判据（成立条件）

1. 死端口（127.0.0.1:1）给出连接失败语义 —— 证明 proxy 串被真正采用；
2. 换内网目标后，错误串里的 host/port **随之替换**，且 502/308/HTTP-0.9/RST 四类语义
   能在同一目标上稳定复现（至少两发一致）；
3. 至少两个网段（如 172.17.0.1 与 172.18.0.1）在同一端口上互为对照、读数一致。

## 证伪条件（务必自查）

- 换任一内网目标后错误串里 host/port 不变（仍固定 127.0.0.1 或固定上游）→ 参数未被采用，结论不成立；
- 四类语义无法随目标稳定复现（抖动）→ 按「不可判定」处理，不要报开放；
- 把 `Connection timed out` 当开放 —— 这是本类探测最常见的误报来源。

## 同宿主其它匿名面（可作为入口清单来源，非本条结论）

- `GET /openapi.json` 匿名 200，列出全部路径（其中仅少数挂 securitySchemes）；
- `GET /default-proxies.json` 匿名回吐整份上游住宅代理池账号口令；
- `/api/long-link/*`、`/api/v1/upi*` 等提链写路由族整体漏挂鉴权。

## 对照阴性（同任务已证否，避免误报）

`GET /api/stripe-instructions-preview?url=http://127.0.0.1:8790/api/health` 与 `?url=http://127.0.0.1:1/`
→ 两发均 400、body 62B、sha1 相同，body `{"detail":"只允许预览 Stripe UPI instructions 链接。"}`
⇒ 该 url 参数被白名单钉死，不具备探测能力，别再往这条路上投入。