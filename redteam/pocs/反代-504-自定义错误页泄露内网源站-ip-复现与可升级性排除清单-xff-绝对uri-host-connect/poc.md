# 反代 504 错误页泄露内网源站 IP：复现 + 可升级性排除清单

## 1. 复现（一次定性）
```bash
# 必须带正确 SNI + --resolve；有系统代理时加 --noproxy '*' 直连，否则代理页会污染判断
curl -sk -m 60 --noproxy '*' \
  --resolve <VHOST>:443:<TARGET_IP> \
  -D - https://<VHOST>/
```
判据：回源超时（常见 45s 左右）后返回 504/502，页面出现
`Connection: <客户端出口IP> (Client) -> <内网IP> (Server)` 与 `Request ID: <epoch秒+微秒+序号>`。
- `Server` 字段 = 被固定的内网 upstream；
- `Request ID` 前 10 位是 epoch 秒，可反推服务器时间；
- 对照同 IP 的其它 vhost（例如返回 200/903B aaPanel 默认页）证明不是整机/TLS 故障。

## 2. 可升级性排除清单（四项，均低成本）
| 探针 | 命令要点 | 阴性判据 |
|---|---|---|
| 客户端 IP 伪造/头部注入 | 同时发 `X-Forwarded-For/X-Real-IP/Forwarded/True-Client-IP/CF-Connecting-IP/X-Client-IP`，值带唯一标记 | 页面无标记回显、`Client` 仍为出口 IP → 不信任转发头 |
| 绝对 URI / SSRF | `curl --request-target 'http://127.0.0.1:8888/' ...` | 仍 504 且 `Server` 仍是原内网 IP → 请求行被忽略 |
| Host/转发主机改写 upstream | `-H 'Host: <内网IP>:<port>'`、`-H 'X-Forwarded-Host: <内网IP>:<port>' -H 'X-Original-URL: /admin'` | 上游不变/无有效响应 → upstream 由 SNI/vhost 配置固定 |
| 开放正向代理 | `printf 'CONNECT <IP>:<port> HTTP/1.1\r\nHost: <IP>:<port>\r\n\r\n' \| openssl s_client -connect <TARGET>:443 -servername <VHOST> -quiet -ign_eof` | 立即 `HTTP/1.1 405 Method Not Allowed`、`X-Content-Type-Options: nosniff`、body `Method Not Allowed` → Go 反代，不支持 CONNECT |

四项全阴性时，该漏洞**只能读**，价值 = 内网拓扑情报，不应继续投入或当 RCE 链起点。

## 3. 坑
- **限流**：同一 vhost 累计约 30 条请求后可能改为约 0.55s 直接断开（TLS 层失败），而其它 vhost 仍正常；后续复现要 1 req/4s+ 且避免突发。
- 有系统/记录代理时必须 `--noproxy '*'` 直连，否则 `--resolve` 可能失效、代理错误页会造成假 200/假超时。
- 只改 `Host` 不改 SNI 时，若前端按 SNI 选 upstream，结果会误导；SNI 与 Host 要分别单独测。
- `Server` 字段偶发为空（不同出口/边缘节点），不要据此判定 SSRF 成功，需重放确认。