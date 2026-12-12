# Sub2API channel-monitor 面匿名可达性标定（负面情报 + 速判法）

## 源码事实（v0.2.20 / v0.2.21 / HEAD 530c5e3 三点挂载一致）
- 用户组（authenticated = v1.Group("") + jwtAuth + BackendModeUserGuard + rateLimiter + auditLog）：
  - GET /api/v1/channel-monitors          （List）
  - GET /api/v1/channel-monitors/:id/status
  - GET /api/v1/channel-monitor-v2/{dimensions,snapshot,models,matrix,errors,users}（另带 mode=v2 guard，mode≠v2 → 403 FEATURE_DISABLED）
- admin 组（adminAuth）：/api/v1/admin/channel-monitors（List/Get/Create/Duplicate/Update/Delete/Run/History）、/api/v1/admin/channel-monitor-templates（7 路由）、/api/v1/admin/channel-monitor-v2/config
- 上游任何版本均【无】匿名/公开 monitor 路由；settings/public 的 channel_monitor_enabled/mode/show_quota/hide_user_ranking 只是已登录 dashboard 的展示开关。

## 黑盒速判（任意 Sub2API 部署，4 发定性，gin 三态 oracle）
1. GET /health → 200 {"status":"ok"}（阳性对照，排除 catch-all 401）
2. GET /api/v1/channel-monitors → 401 68B {"code":"UNAUTHORIZED","message":"Authorization header is required"} = 用户组路由存在（jwtAuth）；404 18B = 未注册
3. GET /api/v1/admin/channel-monitors → 401 58B {"code":"UNAUTHORIZED","message":"Authorization required"} = adminAuth；404 18B = 未注册
4. GET /api/v1/channel-monitor（注意：单数形式不是路由，必 404 18B——路由是复数 channel-monitors）
任一路径出现 200 JSON 数据回显才升级为未授权泄露 finding；否则匿名面封闭。

## fork 分歧信号
部署版 settings/public 回显 channel_monitor_mode="custom"，而上游 normalizeChannelMonitorMode（setting_public.go:393，v0.2.20 同）只接受 v1/v2、其它值归一化为 v1 且回显归一化值——"custom" 原值回显 = 部署 fork 改动了该代码路径（或新增第三种 mode）。对该 fork 的一切源码推断需黑盒标定后采信。

## 判定边界
- 用户组端点需用户 JWT；若目标注册/登录被 Turnstile/验证码挡死（无用户态可获得），则整个 monitor 面匿名+凭据双不可达，直接收口。
- show_quota=false / hide_throughput=true / hide_user_ranking=true 只影响【已登录用户】视图的服务端剥离；admin 恒见全部。
- api.laogou.org 0.2.20a 实测 /status（根路径）→ 200 SPA fallback HTML，非 fork 新增 JSON 端点。