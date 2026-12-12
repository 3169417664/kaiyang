# imgsm.smone.me /api/fetchRes —— 未鉴权开放 URL 抓取回显（CF Worker）

## 1. 资产与入口
- 入口：`POST https://imgsm.smone.me/api/fetchRes`
- 实现：Cloudflare Worker（GET 同路径返回 `error code: 1101`，即 Worker 异常页，用来侧面证明 handler 在 Worker 内）
- 鉴权：无（零 Cookie、零 Authorization、零 Referer 校验）

## 2. 请求形态
```
POST /api/fetchRes HTTP/2
Host: imgsm.smone.me
Content-Type: application/json

{"url":"https://example.com/"}
```

## 3. 实测回显
### 3.1 正常抓取（判据：上游 body 原样回传）
```
HTTP/2 200
content-type: text/html

<!doctype html><html><head><title>Example Domain</title>...
```
- 577 字节，`last-modified: Wed, 05 Nov 2026 00:00:00 GMT`，即 example.com 的真实响应头 —— 证明是服务端抓取后回显，不是本地伪造/静态缓存。

### 3.2 方法侧证
```
GET /api/fetchRes  →  HTTP/2 200, 17B
error code: 1101
```
`1101` = Cloudflare Worker 抛异常，说明该路径确实挂着 Worker 脚本，POST 分支才是有效 handler。

### 3.3 边界（内网/裸 IP 被拦）
```
POST /api/fetchRes
{"url":"http://127.0.0.1:8000/healthz"}

HTTP/2 200, 17B
error code: 1003
```
`1003` = Cloudflare `Direct IP access not allowed`。裸 IP、`localhost`、私网 IP 一律在 CF 层被拒，请求根本没到 Worker 的 fetch。

## 4. 影响定性
- 可当**开放代理 / 服务端 URL 抓取**使用：任意公网 URL 由目标方代为发起并回显。
- 可被滥用为：隐藏来源的内容托管与上报（日志里只留目标域出口 IP）、以目标身份代抓第三方接口（刷计数、触发对方 webhook、绕过第三方 Referer/IP 白名单）、第三方资产滥用。
- 不能当内网穿透用：CF 的 1003 拦截挡掉了 `IP:port` 直连；只有「公网域名解析到内网」这一类链路才可能绕过。

## 5. 复现检查清单
1. `Content-Type: application/json` 必须带，body 为 `{"url":"<公网 URL>"}`。
2. 判据是**上游真实内容**：比对 `last-modified` / `etag` / 页面标题，不要只看 200。
3. 字段名变体优先试 `url` → `imageUrl` → `src` → `link`；GET `?url=` 也试一次。
4. 看到 `1101` 说明路径对、body/参数形态不对；看到 `1003` 说明目标是 IP 直连，换公网域名。
5. 要验证「真的是服务端出的网」，用一个记录访问日志的自控域名，看命中来源 IP 是否为 CF 出口段，而不是你的客户端 IP。

## 6. 修复方向（给防御方）
- 对 `url` 做 allowlist（只允许自家图床域名），而不是黑名单。
- 解析后校验 IP 落在公网段，禁止私网/环回/链路本地/云元数据段（169.254.169.254）。
- 限制响应体大小与超时，禁止回显上游完整 body（只回二进制图片并按 content-type 白名单校验）。
- 加鉴权（签名 token / Referer 白名单不足以防滥用）。