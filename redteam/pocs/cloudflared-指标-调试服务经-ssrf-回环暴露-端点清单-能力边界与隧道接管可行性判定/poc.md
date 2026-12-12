# cloudflared metrics/20241 经 SSRF 可达时的端点与边界（实测 2026.10.4）

## 端点清单（均为 GET，无鉴权）
| 路径 | 结果 | 价值 |
|---|---|---|
| /healthcheck | 200 "OK" | 判活 |
| /ready | 200 {"status":200,"readyConnections":N,"connectorId":"..."} | 连接器 ID、HA 数量 |
| /config | 200 JSON：ingress（hostname→本地 service）、originRequest、warp-routing；access.teamName 可判断是否挂 CF Access | 内网 origin 端口与拓扑 |
| /metrics | 200 Prometheus；build_info{version,goversion}、cloudflared_tunnel_ha_connections、response_by_code | 版本/流量画像 |
| /diag/system | 200 主机名、OS/内核、磁盘、内存 | 主机指纹 |
| /diag/tunnel | 200 tunnelID、connectorID、各 edge 地址、icmp_sources(内网 IP) | **tunnelID** |
| /quicktunnel | GET/POST 均 200 {"hostname":""}（未启用 quick tunnel） | 无 |
| /debug/pprof/、/debug/pprof/goroutine?debug=2 | 200；全栈约 80KB，runWithCredentials 参数泄露 AccountTag(len32)、TunnelID(len36)、TunnelSecret 仅前 4 字节 | 凭据结构部分泄露 |
| /debug/vars | 200，仅 memstats（cmdline 已被 cloudflared 过滤） | 无 secret |
| /debug/pprof/cmdline | 404（被禁用，避免 token 泄露） | 无 |
| /token、/management、/diag/network、/diag/proxy | 404 | 无 |
| PUT/POST /config | 返回与 GET 相同的配置（handler 忽略方法），**无写语义** | 不能改 ingress |

## 能力边界（别浪费时间）
- 不能通过 /config 写 ingress；不能通过 /quicktunnel 创建指向任意 origin 的隧道（返回空 hostname）。
- tunnel token = AccountTag + TunnelID + 32B TunnelSecret；栈里 secret 被 Go 截断为 `{0x5a,0x44,0xcc,0x2b,...}`，**无法还原**，不能注册恶意 connector 接管隧道。
- 无文件读取/命令执行面（协议层 file/gopher/unix 由上游代理自身拒绝时也拿不到）。
- 仍值得做的：/diag/tunnel 的 tunnelID 可用于识别资产；/config 泄露的内部 origin 端口可继续 SSRF 横向；/debug/pprof/goroutine 可确认版本与凭据结构。

## 端口/协议判据
- 回环扫描：存活返回服务自身响应；连接拒绝→代理立即 502；不可达→挂起超时。
- 同宿主常见只有 <业务端口> 与 20241；cloudflared 默认只绑 127.0.0.1，因此只有 SSRF 可达时才暴露。
- 公网若 20241 也被过滤，则主机侧仅 SSH 可能开放（注意云元数据 user-data 常含 admin/sudoers/authorized_keys，但无私钥仍无法登录）。

## 类似目标打法
1. 先 /ready + /diag/tunnel 判型与拿 ID。
2. /config 看是否有多个 hostname → 多个内部 origin 端口。
3. 用同一 SSRF 扫这些 origin 端口，尝试未授权服务（数据库/管理面板）。
4. 只有拿到完整 token/私钥才谈接管或登录，否则按信息泄露收口。