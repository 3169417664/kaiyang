## 场景
目标返回 `403 + cf-mitigated: challenge`，且随机路径/ robots / API 全部同一挑战（=主机级、路径无关）；curl 改 UA/编码均无效。同时目标应用对源 IP 有封禁（响应如 `Ban: current IP x.x.x.x is blocked`）。

## 过盾（Playwright）
```python
b = await p.chromium.launch(headless=False, args=[
    "--no-sandbox","--no-proxy-server","--disable-blink-features=AutomationControlled",
    "--host-resolver-rules=MAP target.example 104.26.12.22"])
ctx = await b.new_context(ignore_https_errors=True, viewport={"width":1366,"height":900})
await ctx.add_init_script("Object.defineProperty(navigator,'webdriver',{get:()=>undefined});")
pg = await ctx.new_page(); await pg.goto("https://target.example/")
# 每 2s 轮询 title；对 challenges.cloudflare.com iframe 取 frame_element().bounding_box()
# 先点 (box.x+30, box.y+h/2) 再点中心，通常 5~20s 内 title 变化
```
- 必须 `xvfb-run -a python3 ...`（headless=False 但无显示）。
- 过盾后**只能在同一个 ctx/page 里用 page.evaluate(fetch(...)) 发请求**；把 cf_clearance 拷给 curl 会因 TLS 指纹不同重新被挑战。
- 若一直停在 Just a moment：先 sleep 8~10s 等 Turnstile iframe 渲染，再点；有的站点需要点两次。

## 源 IP 封禁/限频绕过（Linux，需 root）
```bash
ip -6 route replace 2606:4700:20::681a:d16/128 via 2a01:e5c0:f46e::1 dev net0 src 2a01:e5c0:f46e:77::a1
ip -6 route get 2606:4700:20::681a:d16   # 确认 src 生效
```
- 要把目标全部 AAAA 都加上 /128 路由，避免浏览器选到未改写的地址。
- 不同 /64 通常有独立风控；实测一个 /64 被 ban 时换 /64 即恢复。
- **测完 `ip -6 route del <ip>/128` 清掉**，否则会影响同机其它 worker 的出口。

## 注意
- deny 响应可能按 /48 或时间生效，不一定是精确 IP；先做对照（另一 /64 同请求）再下"可绕"结论。
- 该配方只用于授权范围。`--no-proxy-server` 是为了让浏览器出口与 route src 生效；若平台要求留痕，改用平台代理需自行权衡（MITM 可能影响 Turnstile）。