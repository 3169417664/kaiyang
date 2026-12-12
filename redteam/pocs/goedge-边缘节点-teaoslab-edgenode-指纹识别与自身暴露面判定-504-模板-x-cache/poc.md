# GoEdge 边缘节点识别与暴露面判定

## 指纹（任一命中即可高度怀疑，命中 2 条以上基本确证）
1. **上游超时页模板**（最硬的指纹，逐字节）：
```html
<h1>504 Gateway Timeout</h1>
<p>The site is unavailable now, cause: Read origin site timeout.</p>
<address>Connection: <client-ip> (Client) -&gt; <origin-ip> (Server)</address>
<address>Request ID: <19位数字>.</address>
```
其他 cause 文案（如源站连接失败）同属该模板；源码 internal/nodes/http_request_error.go:111 + httpStatusPageTemplate。
2. **X-Cache: BYPASS** 头（常见形态 `BYPASS, Status: 403`、`BYPASS, Content-Length`、`BYPASS, Set-Cookie`；老版本只有 `BYPASS`）。
3. **OPTIONS * **（原始请求行 `OPTIONS * HTTP/1.1`）→ `200 OK`、`Content-Length: 0`、仅 Date 头、无 Server 头 —— Go net/http 内置 server-wide OPTIONS。
4. 400 `invalid header name` / 501 `Unsupported transfer encoding` 纯文本（Go http.Server 原文），与后端 nginx 的 HTML 错误页形态不同。
5. 版本线索：X-Cache 是否带 `, 原因` 后缀（带=较新版本）；错误页中英双语取 Accept-Language。

## 关键结论（GoEdge 边缘节点自身暴露面）
- 节点主 HTTP 服务用自定义 listener/handler，**不注册 pprof/expvar/metrics/health 等任何 handler**；所有未知路径原样转发上游。全仓唯一 pprof 引用在 cmd/edge-node/main.go:9 的 `_ "net/http/pprof"`，仅 `edge-node pprof -addr`（默认 127.0.0.1:6060，http.ListenAndServe(addr,nil)）时挂载。→ 探测 /debug/pprof/ 等基本无意义，除非运维显式开了 pprof 子命令。
- **无鉴权的健康检查头**：`X-Edge-Health-Check-Key: base64(JSON)`，JSON 里 `{"onlyBasicRequest":true}` 时节点直接 doEnd，不回源，返回 200/0B；默认（不带 accessLogIsOn）把该请求的节点访问日志与统计关闭（http_request_health_check.go）。可用于指纹、探测节点存活、以及让请求在节点层不留访问日志——但不会取回任何上游数据。
- **缓存清理**：`PURGE` 方法 + `X-Edge-Purge-Key: <站点PurgeKey>`，仅当站点 Cache.PurgeIsOn=true 生效（http_request_cache.go:103），默认关闭。预热 `X-Edge-Cache-Action: fetch` 只接受 127.0.0.1/[::1]。
- ACME：仅 `/.well-known/acme-challenge/` 且站点启用；其余路径无内建 handler。
- Host 路由：按 Host 白名单选上游，未知 Host 直接断连（无 HTTP 响应）；Host 带尾点/带端口仍可路由。
- 管理面在独立进程：EdgeAdmin(默认 7788)、API 节点(8001)，节点只出向连接 API 节点；节点状态/访问日志查看器只监听 unix socket。→ 在边缘节点 443 上打“管理 API”是空方向。

## 实战用法（判定是否有 GoEdge 在其前面）
```bash
# 1) 直接点路径看是否被 Go 层拒绝/自生成
curl -sk -m 8 --noproxy '*' --resolve <host>:443:<ip> -X OPTIONS --request-target '*' https://<host>/ -D -
# 2) 健康检查头（无鉴权）
K=$(printf '{"onlyBasicRequest":true}' | base64 -w0)
curl -sk -m 8 --noproxy '*' --resolve <host>:443:<ip> -H "X-Edge-Health-Check-Key: $K" -D - https://<host>/api/xxx.php
# 200 + Content-Length: 0 + 仅 Date 头（无 Server/X-Cache）= 命中
```
## 负面情报
- 本地 CVE 语料对 GoEdge/CDN 无命中；公开检索（grep.app/Sourcegraph/DDG）对错误页原文 0 命中（中文私有项目未被索引）——不要指望按文案搜到 POC。
- GoEdge 边缘节点不提供入向管理 API，缓存 PURGE 需站点密钥，故“靠节点自身拿权限”这条路在只有 443 时基本走不通；价值在于：确证产品后，把精力转向其后端（本例是 aaPanel+nginx+PHP），并可用健康检查头做低频免日志探测。