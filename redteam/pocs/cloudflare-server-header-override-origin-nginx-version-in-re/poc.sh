# CDN 覆盖 Server 头，但正文页脚照样泄源站 nginx 版本

实例：crownixbet.com / www.crownixbet.com（Cloudflare 前置，源站 nginx/1.18.0 (Ubuntu)）
来源：task#240 / finding_id=3357（verified / confirmed / low）

## 1. 为什么值得单独记一条

常规「看 `Server` 头判 nginx 版本」在 CDN 站上直接失效：
```
HTTP/1.1 301 Moved Permanently
Server: cloudflare
Location: https://<domain>/<path>
cf-cache-status: DYNAMIC
```
但**响应体**是源站 nginx 生成的：
```html
<html>
<head><title>301 Moved Permanently</title></head>
<body>
<center><h1>301 Moved Permanently</h1></center>
<hr><center>nginx/1.18.0 (Ubuntu)</center>
</body>
</html>
```
178B，`grep -ci cloudflare` = **0** —— 说明不是 CF 自己的错误页（CF 的格式是
`<hr><center>cloudflare</center>`），CF 只透传/缓存了响应头并改写 `Server`。

## 2. 复现

```bash
H='<domain>'
curl -sS --noproxy '*' -D hdr80.txt "http://$H/cx$(date +%s)" -o body80.html \
     -w 'code=%{http_code} size=%{size_download}\n'
grep -iE '^(server|location|cf-cache-status):' hdr80.txt
grep -oE 'nginx/[0-9.]+ \([A-Za-z]+\)' body80.html
```

本次实测结果：
| 探测 | 结果 |
|---|---|
| `GET http://<apex>/cx1794probe` | 301 / `Server: cloudflare` / 178B / `nginx/1.18.0 (Ubuntu)` |
| `GET http://www.<apex>/cx1794probe` | 301 / 178B / 同签名 |
| `GET https://<apex>/cx1794probe`（对照） | 200 / 1849B 品牌 404 页，**无**版本号 |
| `--resolve` 到另一个 CF 边缘 IP | 同签名（排除单节点缓存） |
| `POST http://<apex>/api/v1/auth/login` | 同样返回该 178B 页（不因方法/路径变化） |
| 3 轮 × {apex, www} | 6/6 一致 |

## 3. 判据（三条同时成立）

1. 响应头 `Server: cloudflare`（或其它 CDN 值），但**正文**出现 `nginx/x.y.z (Ubuntu)`；
2. 正文不含 `cloudflare` 字样（≠ CF 自带错误页）；
3. HTTPS 侧同路径是应用自己的页面/404，无版本号（证明泄露面仅在 80 跳转/默认 server 块）。

## 4. 拿到版本之后

- `nginx/1.18.0 (Ubuntu)` = Ubuntu 20.04 默认打包版；`1.24.0` = 24.04。用于反代精确版本画像与同构建舰队归并。
- 该版本本身无对应高危 n-day（不要硬升级定性），价值在于：
  ① 证明源站是常规 LEMP 主机（不是 CF Pages/Workers 纯静态托管）；
  ② 与「应用经 127.0.0.1 HELO / 真实出网 IP」类事实联动，可辅助定位真实源站；
  ③ `server_tokens` 未覆盖默认/跳转 server 块 ⇒ 该机 vhost 是逐个手工配的，值得顺着默认站继续摸（stub_status、phpMyAdmin、50x 页）。

## 5. 失败原因

| 现象 | 原因 |
|---|---|
| 正文只有 `nginx`，无版本 | 该 server 块开了 `server_tokens off` |
| 正文出现 `cloudflare` | 那是 CF 自己生成的页，源站根本没回 |
| 只取到缓存体（旧版本号/无版本） | 用不存在路径 + 随机 query，并看 `cf-cache-status` |
| 000 / TLS EOF | 走了本地/平台代理，加 `--noproxy '*'` |