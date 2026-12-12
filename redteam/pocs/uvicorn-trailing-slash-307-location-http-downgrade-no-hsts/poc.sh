# 尾斜杠 307 的 Location 被降级成 http://（uvicorn 不信任代理头）+ 无 HSTS

## 根因
- 反代（Caddy/nginx）终止 TLS，转发到后端是明文 http + `X-Forwarded-Proto: https`
- uvicorn 默认 `--proxy-headers` 未启用 / `--forwarded-allow-ips` 未覆盖反代地址，ASGI scope 里 `scheme=http`
- Starlette 的路由层在 `redirect_slashes=True` 时对 `/path/` 返回 307 `RedirectResponse(url=request.url_for(...))`，`request.url` 用 scope 的 scheme → 拼出绝对地址 `http://host/path`

结果：**一个纯 HTTPS 的客户端被服务端主动指去明文口**。

## 判据（任一条不成立即证伪）
1. `GET https://<host>/<route>/` → `307` 且 `location: http://<host>/<route>`（不是 `https://`，也不是相对路径 `/route`）
2. 显式注入 `X-Forwarded-Proto: https` 或 `Forwarded: proto=https` 后 location **仍**是 `http://` ⇒ 坐实后端不信任代理头（不是边缘/客户端问题）
3. 同源任意响应头里**没有** `Strict-Transport-Security` ⇒ 浏览器不会强制升级，降级窗口长期存在
4. `curl -L -v` 可直接观察到 `Trying <IP>:80` 后发出的明文 `GET ... HTTP/1.1`

## 复现
```bash
H='currencies.<主域>'; IP='<源站IP>'
C="curl -sk --noproxy '*' --resolve $H:443:$IP"

$C -D - -o /dev/null "https://$H/v1/rates/raw/"
# HTTP/2 307
# location: http://currencies.<主域>/v1/rates/raw
# server: uvicorn
# via: 1.1 Caddy
# content-length: 0

$C -D - -o /dev/null -H 'X-Forwarded-Proto: https' "https://$H/v1/rates/raw/"
$C -D - -o /dev/null -H 'Forwarded: host=evil.example;proto=https' "https://$H/v1/rates/raw/"
# 两发 location 均仍为 http:// （证伪条件未触发）

$C --resolve $H:80:$IP -L -v -H 'Authorization: Bearer CANARY_ABC123' \
   "https://$H/v1/rates/raw/" 2>&1 | grep -E '^[<>] |Trying'
# * Trying <IP>:80...
# > GET /v1/rates/raw HTTP/1.1          ← 明文 HTTP 发出
# < HTTP/1.1 308 Permanent Redirect
# < Location: https://currencies.<主域>/v1/rates/raw

$C -D - "https://$H/healthz" | grep -i strict        # 无输出 = 无 HSTS
$C -D - -o /dev/null -H "Host: $H" "http://$IP/v1/rates/raw"   # 308 跳回 https（明文口不挂业务）
```

## 危害面（怎么判级，别夸大）
- **确实暴露**：跟随跳转的那一次明文请求——请求行路径、`Host`、`User-Agent`；若客户端是浏览器 `fetch` / 部分 SDK 会保留自定义头，`Authorization: Bearer` 或 Cookie **直接走明文**，同链路中间人可读可改
- **不暴露**：明文口通常只 308 跳回 https，不承载业务数据（要单独验证，若 80 端口直接 200 给业务数据，危害升一级，另按明文平行入口条目处理）
- 无 HSTS ⇒ 无法靠浏览器策略关掉这个窗口；首次访问（无 preload）仍可被整站 SSL-strip
- 定级参考：不加 HSTS 且仅在跳转瞬间暴露 → low；若实测到凭据回显/明文业务数据 → 升 medium/high

## 失败 / 常见误判
- **用 `curl -L` 看不到 Authorization 明文**：curl 默认跨 scheme 不转发 Authorization，这是 curl 的行为，不是漏洞不存在——要用浏览器 fetch 或手动构造 80 端请求验证
- 走平台 mitm 代理 / CDN 边缘：会看不到源站真实行为，必须 `--noproxy '*'`，前置是 CDN/WAF 时加 `--resolve <host>:443:<源站IP>` 保留 SNI
- 只测 `/` 往往不触发：尾斜杠重定向只发生在注册了无斜杠路由的**子路径**上（`/v1/x` → `/v1/x/`），要照着 `/openapi.json` 里的真实路由逐个试
- 302/301 同理；307 只是保留方法与 body
- FastAPI 侧修复：uvicorn 加 `--proxy-headers --forwarded-allow-ips=<反代IP>`，或反代直接改写 Location 为相对路径；同时补 `Strict-Transport-Security`