# cs_agent 弱口令+TOTP ≠ chat-fly 管理会话（阴性）

## 适用/结论
- 场景：已拿到 go-fly MySQL（`go-fly` 库）读权限，表 `cs_agent` 的 `password` 是无盐 32 位 MD5（实测 467 席中 56 席 = md5('123456')），`google_key` 为 32 位 base32 明文 TOTP 种子（396 席非空），想拿这些身份去登 `apiv2.<domain>/v1/admin/login`（chat-fly/GoFly SaaS 管理 API）。
- 结论：**不通**。5/5 个启用态样本（email + 123456 + 实时 TOTP）在公网与 istio 源站两条信道上一律 `HTTP200 {"code":12026,"msg":"用户名或密码错误"}`，无 Set-Cookie/token。
- 对比：同接口对 PostgreSQL `ansiox.ans_agent` 的账号（见 kb#39733）可用同样的 username/password/code 一次登录成功 → 说明接口本身没问题，是**用户库不同**。

## 为什么（判据）
1. `code:12026` 是通用错误：空体 `{}`、不存在账号、错码 `000000`、口令错、真实账号+正确 TOTP 全部返回同一 `{"code":12026}` ⇒ 无账号存在性 oracle，不能据 12026 下「账号不存在」的硬结论，但足以证明「拿不到会话」。
2. 不是 IP 白名单问题：把 `X-Forwarded-For` 设成该坐席 `whitelist` 列里的 IP，仍 12026（若存在该账号且仅被白名单挡，按该体系常规会回「IP 未在白名单」的专门文案）。
3. 不是 CDN 伪装：直连 istio 源站 `http://10.2.139.34:8080` 与 `http://10.2.146.145:8080`（`Host: apiv2.chat-fly.com`，响应头 `server: istio-envoy`）结果与公网逐字一致，响应头无 Set-Cookie。
4. 没有替代坐席登录口：`POST /v1/{agent,user,kefu}/login` 均为 404 `Not Found`（9B，Go 默认 404）；`/v1/visitor/login` 只回 `{"code":1,"msg":"tenant not found"}`。即唯一凭据口就是 `/v1/admin/login`，已测尽。

## 复用要点
- 若后续仍想做这条链，先确认 chat-fly 侧是否新增了对 go-fly MySQL 用户库的适配（新构建/新登录路由/新增 tenant 参数），否则别重复尝试。
- 真要拿 chat-fly 管理会话，应回到 `ansiox.ans_agent` 那条凭据面（kb#39733），而不是 go-fly 的 `cs_agent`。
- 顺带一提：本任务里曾确认可用的 APISIX 残留 PG 只读路由 `/zzpg2?q=<base64(SQL)>` 在 2026-11-19 19:00Z 复查时已改为恒定返回 `SQL_OK cols=1 cmd=SELECT 1 nrows=1`，不再执行传入 SQL（使用前需重新确认契约）。