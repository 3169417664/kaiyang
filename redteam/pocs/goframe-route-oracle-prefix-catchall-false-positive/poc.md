# 问题
GoFrame 站点做「路由是否存在」枚举时，用「随机路径 → 404/9B」当基线，会把**前缀级 catch-all** 误判成「已注册业务路由」，进而给规划者送出错误线索（本次真实踩坑）。

# 基线指纹（GoFrame 默认）
- 未注册路径：HTTP 404 / 9B / `Content-Type: text/plain; charset=utf-8` / body 逐字节 `Not Found` / md5 `9d1ead73e678fa2f51a70a933b0bf017` / `Server: GoFrame HTTP Server` + `Trace-Id: <32hex>`
- 无 SPA 兜底的 GoFrame 站点：任意未知路径都回这一份，**不会**回 HTML 首页

# 误判机制（必须两级对照）
只做一级对照：
  随机 `/zz<rand>`            → 404/9B   ⇒ 结论「没有根级兜底」
  候选 `/api/v1`              → 302→`/user-new/`  ⇒ **误判为「/api/v1 已注册」**
真实情况：`/api/*` 整个前缀挂了 catch-all 跳转（GoFrame 常见的前端入口跳转 `g.Redirect` 或中间件），
`/api/<任意随机串>`、`/api/v1/<任意随机串>` 全部 `302 / 5B / Location: /user-new/`，
与 `/api/v1`（无子路径、带尾斜杠）**md5 逐字节相同**（本例 `5d695cc28c6a7ea955162fbdd0ae42b9`）。

# 正确判据（两级前缀探针）
1. 根级：`GET /zz<rand>` → 记基线。
2. **前缀级**：对每个待判前缀 P 发两条
   - `GET P/zz<rand>`（一级子随机）
   - `GET P/v1/zz<rand>` 或 `P/<子段>/zz<rand>`（二级子随机）
   若两条与「候选自身」响应逐字节相同 ⇒ 该前缀是 catch-all，**候选未注册**，不得当命中。
   若 `P/zz<rand>` 回到 404/9B 基线而 `P/v1` 有独立响应 ⇒ 候选才是真注册路由。

# 同站复用注意
- 同一站点的品牌域名（Caddy vhost）与 IP:port 直连常共享同一路由表（本例 sora.ppchat.vip:443 与 :38300 双 Server 头 Caddy+GoFrame），换域名/入口不构成绕过，**不必重复枚举**。
- GoFrame 的 debug/admin 自省面（/debug/pprof、/debug/vars、/metrics）常挂在**独立 admin server 的另一个端口**，业务端口实测可为 404/9B；在业务端口测全阴不等于主机上没有 pprof，要换端口。
- GoFrame 静态 handler 对「目录路径」和「不存在文件」都给 `200 + 空体`（`Content-Length: 0`），**没有 404 oracle**；判静态文件是否存在只能靠字节数/md5 对拍。目录列举能力判据是「200 空体」= 不列举，`403 + "Forbidden"` = 显式拒。

# 实测（2026-11-12，152.53.231.189:38300）
13 条框架候选（pprof×4、debug/vars、metrics、health、swagger×2、openapi.json、api.json、admin-api/info、manage-api/info）+ /debug 全部 404/9B 同 md5 ⇒ 业务端口未挂自省面。
`/images/receiptFile/20261112/` → 200/0B（不列举）；`/public/uploads/20250415/` → 403/9B `Forbidden`（不列举）。