## 原理
Next.js 内置 image optimizer 的 `/_next/image?url=<URL>&w=64&q=75` 会用服务端 fetch 取回 url 指向的资源。
若 next.config 的 `images.remotePatterns` 残留 `{protocol:'http', hostname:'localhost'}`（开发配置上线常见），
则匿名者可让服务端向 `http://localhost:<port>/<path>` 发请求，并把图片类响应原样回传。

## 四态判读口径（实测校准，可直接复用）
| 响应 | 含义 |
|---|---|
| 400 / 30B `"url" parameter is not allowed` | hostname/protocol 不在 remotePatterns，或 IP 字面量被 Next private-IP 检查拦（**未发请求**）|
| 400 / 43B `The requested resource isn't a valid image.` | 上游返回 2xx 但非图片（**已发起取回，盲 SSRF 成立**）|
| 404 / 57B `"url" parameter is valid but upstream response is invalid` | 上游返回非 2xx（可区分上游 404/401/403/500 状态码 oracle）|
| 200 + image/* (任意长度) | 上游是图片，optimizer 把响应体原样回传（**可读回图片类数据**）|
| 500 / 21B Internal Server Error | 已过白名单但 fetch 失败（DNS/连接拒绝/证书）→ 端口探活判据 |

## 探测步骤
1. 正面基线：`url=https%3A%2F%2F<已知外网图>`，200 image/* 即 optimizer 启用且远程放行。
2. localhost：`url=http%3A%2F%2Flocalhost%2Ffavicon.ico&w=64&q=75`，200 image/x-icon 即 SSRF 读回成立。
3. 状态码 oracle：`url=http%3A%2F%2Flocalhost%2F` → 400/43B；`url=http%3A%2F%2Flocalhost%2F<不存在路径>` → 404/57B。
4. 端口扫描：逐个 `http://localhost:<port>/`，500/21B=连接拒绝，400/43B=端口有服务且返回非图片。
5. 身份确认：把经 SSRF 取回的 favicon 与公网 favicon 比 MD5，判断 localhost:80 是否为应用自身。
6. 阴性对照必做：`http://127.0.0.1/`、`http://0x7f000001/`、`http://[::ffff:127.0.0.1]/`、`http://169.254.169.254/` 预期 400/30B（private-IP 检查只认 IP 字面量，不认 localhost 主机名）。
7. 鉴权：optimizer 的 fetch **不转发原请求 Cookie/Authorization**，所以本地来源不豁免鉴权（/api 仍 401/403）。

## 局限与绕过
- IP 字面量（含十六进制/IPv6 映射）、`localhost.`（尾点）、其它内网主机名均 400/30B；大小写 `LOCALHOST` 可匹配（URL 规范化）。
- 想打到 IMDS/其它内网主机需：允许域上的 302 开放重定向（fetch 默认 follow 且重定向后不再校验）、或在 localhost:80 上找到带 URL 参数的服务端代理做二段 SSRF。
- 若 localhost:80 就是应用自身，本条风险降为 low，但仍可做容器内端口/路径探测，且容器新增 sidecar 后即成可打点。