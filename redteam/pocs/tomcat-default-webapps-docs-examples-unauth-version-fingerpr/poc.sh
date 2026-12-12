# Tomcat 默认安装面探测（/docs + /examples + Manager 判据）

## 前置条件
- 能直连源站 IP:443；本机若有系统代理，必须 `--noproxy '*'`（平台记录代理会合成假 301/200，直接毁掉结论）。
- HTTPS 的 SNI 与 Host 必须同时是该 vhost 的域名，否则落到默认 vhost。
- 目标是 Tomcat（或其前面只做了透明反代、未过滤默认 webapp 路径）。

## 请求（实测记录，2026-11-12 06:08–06:10 UTC / 同日 i7603 复测）
工作目录 /opt/artex/data/tasks/38/i6292（finding_id=225）与 /opt/artex/data/tasks/38/i7603（finding_id=279），工具 curl / python3 requests，直连 34.76.6.114（DNS A 记录，不经 Cloudflare）。

```
curl -sk --noproxy '*' --resolve virtuals.betika.co.tz:443:34.76.6.114 https://virtuals.betika.co.tz/docs -D -
→ HTTP/1.1 302，Location: /docs/          # Tomcat DefaultServlet 目录重定向，证明 /docs 目录存在

curl -sk --noproxy '*' --resolve virtuals.betika.co.tz:443:34.76.6.114 https://virtuals.betika.co.tz/docs/ -D -
→ HTTP/1.1 200
  Content-Length: 17291
  ETag: W/"17291-1580941813000"
  Last-Modified: Wed, 05 Feb 2020 22:30:13 GMT
  Content-Type: text/html
  正文 <title>Apache Tomcat 8 (8.5.51) - Documentation Index</title>
  # 版本 8.5.51 + 解包时间 2020-02-05 双证

curl ... https://virtuals.betika.co.tz/examples/
→ HTTP/1.1 200，Content-Length: 1126，text/html   # Tomcat 默认 examples webapp 首页

curl ... https://virtuals.betika.co.tz/examples/servlets/
→ HTTP/1.1 200，Content-Length: 6069，text/html   # 默认 servlet 示例目录页

curl ... https://virtuals.betika.co.tz/manager/html
→ HTTP/1.1 403，Content-Length: 3446             # Manager 应用已部署，拒匿名

curl ... https://virtuals.betika.co.tz/host-manager/html
→ HTTP/1.1 403，Content-Length: 3022

# 阴性对照
curl ... https://virtuals.betika.co.tz/zzq7x9-0d02dfd9
→ HTTP/1.1 404，Content-Length: 724              # Tomcat 默认 404 页（HTTP Status 404 – Not Found）
# /、/actuator、/swagger-ui.html、/api 同样 404 ⇒ 除默认安装面外无自有应用
# 另一次复测用随机串 /zzq9f3a2c-nonexist → 404 / 727B（与 709B 的根 404 页 md5 不同，仍为 Tomcat 原生页）
```

## 端口面（finding_id=279 补充）
```
34.76.6.114: 80 open, 443 open
8009(AJP) / 8080 / 8443 / 22 / 3306 : closed（本机直连 3s 超时）
⇒ CVE-2020-1938 Ghostcat 在端口层直接排除，不必再投 AJP 利用链
```

## 判据汇总
| 探针 | 期望 | 含义 |
|---|---|---|
| GET /docs | 302 → /docs/ | 默认文档 webapp 存在 |
| GET /docs/ | 200 + title 含 `Apache Tomcat 8 (8.5.51)` | 精确版本 + 默认文档未删 |
| ETag / Last-Modified | `W/"<len>-<ms epoch>"` / 2020-02-05 | 解包/安装时间 |
| GET /examples/ | 200 约 1126B | 默认示例 webapp 未移除 |
| GET /examples/servlets/ | 200 约 6069B | 示例 servlet 可列举 |
| GET /manager/html | 403 | Manager 已部署（管理面存在） |
| GET /host-manager/html | 403 | host-manager 同上 |
| GET /<随机路径> | 404 + Tomcat 默认错误页 | 无自有应用，暴露面 = 默认安装面 |
| 8009 | closed | Ghostcat 不成立 |

## 证伪条件
- /docs/ 302 到登录页或返回 403/404（前置反代/SSO/WAF 拦截，或默认应用已删）；
- /examples/ 返回 404；
- 404 页不是 Tomcat 原生错误页（说明前面是别的容器/框架）。
上述任一成立，本结论不成立。

## 失败常见原因
1. 走了代理 → 假响应。加 `--noproxy '*'`；域名解析不可控时 `--resolve host:443:ip` 锁死。
2. 只改 Host 不改 SNI（或反之）→ 落默认 vhost，得到别站内容。
3. 前置 nginx 只拦目录不拦单文件 → 再试 `/examples/servlets/servlet/HelloWorldExample`、`/docs/images/`。
4. 版本只从 404 页脚读到 → 页脚受 server.info 改写影响，以 /docs/ title + Last-Modified 为准。

## 延伸（本版本的可打性判断）
- Tomcat 8.5.51 已修补 CVE-2017-12615/12617（PUT）与 CVE-2020-1938（AJP Ghostcat 需 8009 暴露且版本 <8.5.51；本例 8.5.51 为 Ghostcat 修复后的版本边界，且 8009 closed，不必投入）。
- /examples 演示应用是常被忽略的可交互面：`/examples/servlets/servlet/*` 系列、`/examples/websocket/*`。
- Manager 403 ≠ 不可用：查 tomcat-users.xml 泄露、默认 tomcat/tomcat BASIC 认证（注意锁定策略）。
- 该实例不经 CDN，属旁路源站，通常与主站同项目 → 用 IP 反查同 /24 的 443 资产。
- 影响上限：仅确认默认应用与版本暴露 + 管理端点存在（403）；未使用任何凭据、未利用 CVE、无文件读取/命令执行。