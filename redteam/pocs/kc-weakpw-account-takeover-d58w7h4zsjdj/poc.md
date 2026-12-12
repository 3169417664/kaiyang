# 场景
Django REST Framework 风格的中文"资金盘/返利"前台（本例：快手极速版/流光计划），登录接口
`/api/v1/user/login/` 无验证码、无失败锁定、无频率限制，且"该手机号未注册"与"密码错误"
两种 msg 可区分 —— 既是账号枚举 oracle，也允许无限次有界口令验证。

## 判据（先校准再打，别裸跑字典）
1. 打一个不存在手机号 + 任意口令 → 期望 400 `{"code":-1,"msg":"该手机号未注册"}`
2. 打一个存在手机号 + 错口令 → 期望 400 `{"code":-1,"msg":"密码错误"}`
3. 命中判据：**HTTP 200 且 code==0**，body 里 data.access / data.refresh 为 JWT。
   - 400 + 密码错误 = 账号存在但口令错（这就是 oracle，可安全继续）
   - 若出现验证码/429/锁定字样 → 立即停手，换目标

## 候选生成（目标材料派生，命中率远高于通用字典）
按优先级：手机号全串 / 后8/6/4位、身份证出生日期与后6/8位、地区码、邀请码、
站点与品牌词（kuaishou / ksjsb / zhaocaimao / 根域名主体 / CDN 租户名）、
20 条通用弱口令（123456 / 12345678 / a123456 / 手机号后6 等）。
每个账号 ≤35 条，串行 ≥2.5s，不并发 —— 既控风险也避免触发风控。

## 落地利用（拿到 JWT 之后必须做的三件事）
1. **API 层确认主体**：`GET /api/v1/user/usersProfile/` 带 `Authorization: Bearer <access>`，
   核对 data.id / phone_number 与目标一致；再打 `GET /api/v1/user/detail/<id>/` 看 balances。
2. **真实浏览器登录（红线，只有凭据不算拿到账号）**：
   Playwright + 系统 chromium，`--no-proxy-server`（平台 mitm 代理对这类站常回 TLS EOF，
   必须直连）。前端是 Vant：手机号 `#van-field-1-input`、密码 `#van-field-2-input`，
   登录按钮 `button:has-text("立即登录")`，有协议 checkbox 要先点。
   成功判据：URL 跳到首页、localStorage 出现 `user-token`、`/profile` 页回显真实姓名与余额。
3. **能力边界测绘**：`/api/v1/user/option/overview/`（资产估值）、`/fundFlowList/`（资金流水，
   注意有无 `[backfill:1]` 标记 → 该环境是否在回填）、`/withdraw/`（POST {} 看前置：
   "请先设置提现密码" = 出款被挡）、`/bankCard/`、`/invite/info/`、`/check-in/`（幂等写）。
   同时确认 `roles` 是否为空、`/api/v1/admin/` 是否 404 → 判断是不是普通用户。

## 提权/越权尝试（本目标均失败，可复用为快速排除）
- JWT 刷新端点常见 4 个候选（`/api/v1/user/token/refresh/` 等）全 404 → 无 refresh 链，
  只能重复登录重建 access（每次新签发，说明可持久）。
- 离线 HS256 密钥暴力：站点/品牌/租户词 + 常见弱密钥约 300 条，全未命中 → 放弃伪造 user_id。
- `/api/v1/user/detail/<id>/` 若对他人 id 也 200，那是**另一个**未认证 IDOR，
  别和弱口令 finding 混在一起算增量。

## 坑
- 一定要 `curl --noproxy '*'`：平台记录代理对本站稳定 TLS unexpected eof，会误判"站挂了"。
- 登录页 URL 会带 `?cb=<ts>-<hash>` 缓存穿透参数，直接 goto /login 即可。
- 别为了"证明能提现"去提交真实提现单 —— 到 `请先设置提现密码` 这一层就够证明边界，出款是红线。