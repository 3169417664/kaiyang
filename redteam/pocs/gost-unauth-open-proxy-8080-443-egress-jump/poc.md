# 未授权 gost HTTP(S) 正向代理（8080 / 443 TLS）

## 指纹
- 8080 明文 HTTP、443 为同一 gost 的 TLS 监听，证书是 gost 默认自签：`subject CN=*`、`issuer O=Example Inc.`，`curl -kv https://<IP>/` 后先握手成功再回 `403 Forbidden`（10 字节）。
- 响应语义三态固定：代理成功=上游真实内容；上游不可达=`502 Bad Gateway`（12 字节）；命中黑名单=`403 Forbidden`。
- 无 `Proxy-Authenticate` 头（即不需认证，区别于 407 系）。

## 前置
- 目标 8080/443 可达。本环境/本机直连常见 timeout，需要能到达的境外前置，例如：
  `--preproxy socks5h://<境外socks5>:1080`
- 零凭据。

## 复现
```bash
# 1) 定性：拿外部站点真实内容
curl -sS -i --max-time 8 \
  --preproxy socks5h://<SOCK5>:1080 \
  --proxy http://<IP>:8080 \
  http://example.com/

# 2) 语义对照
curl -sS -i --preproxy socks5h://<SOCK5>:1080 --proxy http://<IP>:8080 http://1.1.1.1:81/        # 502
curl -sS -i --preproxy socks5h://<SOCK5>:1080 --proxy http://<IP>:8080 http://127.0.0.1:8000/      # 403 Forbidden

# 3) TLS 同款入口与默认证书指纹
curl -kv --preproxy socks5h://<SOCK5>:1080 https://<IP>/ 2>&1 | grep -E 'subject|issuer'
```

## 判据
- 成立：第 1 步 200 且正文/响应头来自上游（`Example Domain`、`Server: cloudflare`、`cf-ray`），且第 2 步能同时得到 502 与 403 两种语义。
- 不成立：三态全是 200 本地页（拿到的是前置/本机代理页）= 请求没真正到 gost；或全 407 = 该实例开了认证。

## 能力与边界
- 可作对外出网跳板、换出口 IP；可用来确认目标主机存活与端口开放（此前多节点 RST/超时，经代理即拿到应用层响应）。
- 私网段与回环被黑名单挡成 403，不能直接经它回打本机管理面/内网；内网探测需另找入口或让 gost 侧配置允许。
- 仅 TCP 出网，无 UDP。

## 与既有条目的区别
`kb:http-open-forward-proxy-absolute-uri-request-target` 是 ELB 前置（直连可用、`--request-target` 绝对 URI）；本条是独立 gost 进程、8080/443 双协议、必须境外前置、黑名单响应是 403 明文，判据与利用方式不同，不可直接套用。