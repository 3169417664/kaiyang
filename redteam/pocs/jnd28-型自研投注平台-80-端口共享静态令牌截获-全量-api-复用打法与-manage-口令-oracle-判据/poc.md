# 共享静态令牌随 80 端口明文下发：截获→复用→全量数据

## 判据
- `curl -s -D - http://目标/`：200 返回完整站点 + `Set-Cookie: tk=<静态值>; Path=/; SameSite=Lax`（无 Secure/HttpOnly、无 301 跳 HTTPS）→ 令牌在明文链路暴露。
- 前端 JS 把令牌拼进 API URL（`?k=`），令牌进 URL/日志/Referer。
- 验证复用：`?k=<tk>` 明文调 `/api/license/state` 等 → 200 返回授权码/设备号即闭环。

## 打法
1. 80 端口拿 Set-Cookie 的 tk；2. 明文 `?k=` 或 443 Cookie 复用；3. 按首页 JS 的 API 门户清单逐个 GET 拖数据（license/state、overview、settings、algos、candidates、logs、plan、modstate、priorities）；4. 翻首页 353KB JS 找注释里的架构线索（本例注释直接交代了管理口令 `_owner_req` 全局分支机制与历史 bug）。

## manage 管理口令 oracle 判据（在线爆破可行性评估）
- 缺失/格式不符 k → 401 / 25B `{"error":"unauthorized"}`；口令格式对但错 → 401 / 12B `口令错误`；正确 → 200 管理页。
- 平台口令本身会被识别为「格式对但错」，说明服务端有 token 形状校验；管理口令与平台口令同为 16 位随机串（62 字母表）时在线爆破不可行，109 条针对性字典（域名/设备号/授权码/平台口令本体/常见组合）全 401 即应止损。

## 负面情报（已证否，别再走）
- `/api/tg/proxy/save` 虽接受任意 host:port，但本目标 `/api/tg/probe` 代理分支因服务端缺 `python_socks` 模块在连接前即报 `代理库不可用`，无法用作内网端口探测 oracle。
- role=admin 的用户登录会话不触发 `_owner_req` 全局分支（/api/stats、/api/orders 仍 isolated:true）——跨用户数据只认 manage 随机管理口令。

## 修复建议（给用户）
80→443 301 + HSTS；tk 加 Secure/HttpOnly/SameSite=Strict 并改每会话随机；停用 ?k= URL 传参；补 CSP/XFO/nosniff/Referrer-Policy；server_tokens off。