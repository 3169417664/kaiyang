# 宝塔主面板 8888 外网直连定性闭环（双签名坐实但不可突破）

## 结论
8888 = 宝塔主面板端口，可通过双重签名确认；但安全入口为 8 位随机串，四方法 30+ 路径统一 404，无差分 oracle，外网无法突破。此线应尽早关闭，转向其它入口（888 phpMyAdmin 端口、SSRF 环回、其它服务）。

## 前置条件
- 外网可达目标 8888（无需鉴权）
- curl --noproxy '*' 直连（避开代理干扰）

## 复现步骤与判据

### 1. GET / → 宝塔 Set-Cookie 签名（第一重）
```
GET / HTTP/1.1
Host: TARGET:8888
```
判据：404 + 146B nginx 标准页，但响应头带：
```
Set-Cookie: 5a90c7c1ec3a9818290533a2592cf489=; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Max-Age=0; Path=/
```
32 位 hex 的 cookie 名即宝塔面板会话 token 名，且 GET / 也有 Set-Cookie —— 说明 8888 非空 server 块，确认为宝塔主面板。

### 2. GET 路径面无差分（安全入口未命中）
GET 遍历：/login /safe /api/panel /upload /static /login/ /ajax /system /config /public /download /safe_entrance /login.html /login.php /auth /v1 /api /API /websocket /ws /json /request /files /crontab /database /site /firewall /soft /plugin
→ 全部统一 404/146B，无登录页、无 JSON、无 Set-Cookie 差分。现代宝塔登录路径为 /<8位随机串>/login，猜不中即到不了认证层。

### 3. POST /login 同构 404
```
POST /login HTTP/1.1
Host: TARGET:8888
Content-Type: application/x-www-form-urlencoded

username=admin&password=admin
```
→ 与 GET 同构 404，登录接口不可达（请求进不了安全入口前缀）。

### 4. HEAD/OPTIONS 差分 → 暴露宝塔 Python 后端（第二重签名，定性关键）
```
HEAD / HTTP/1.1
Host: TARGET:8888
```
→ 响应：
```
HTTP/1.1 404 NOT FOUND
Content-Type: text/plain; charset=utf-8
Server: nginx
Content-Length: 0
```
大写 "404 NOT FOUND" + text/plain 空体 = 宝塔 Python 后端（Flask/BT-Panel 风格）默认 404，与 nginx 146B 页不同源 —— 证明请求实际被代理到宝塔后端，8888 确认是主面板端口而非空反代。（对 /login /api /system /config /public /ajax /download /files /safe 及随机串 /zzz-abc-123 均 HEAD/OPTIONS 同样签名。）

### 5. 无 TLS、无 cookie oracle（排除最后两条路）
- `GET /` 带 `Cookie: <token名>=test` → 与基线 404 完全一致，无 cookie 校验 oracle
- `https://TARGET:8888/` → curl error:0A00010B wrong version number，端口无 TLS

## 失败常见原因 / 何时该放弃
- 所有路径统一 404 是预期（安全入口生效），继续爆破路径只会撞同一 404，无信息增益
- 想拿 8 位安全入口：外网盲猜空间 16^8≈43 亿，不现实；应转向 SSRF/本地文件读取/其它服务泄露（如 /www/server/panel/data/admin_path.pl 路径下的读取原语），而非 HTTP 层枚举
- 若某天 GET / 突然出现登录页 → 安全入口被设为 /（管理失误），立即打 /login

## 关联
- 同目标 888 端口（宝塔 phpMyAdmin 端口）见 SSRF 环回探测条目（id 2518/2519）
- LyLme Spage apply SSRF 十六进制环回绕过见 id 2533