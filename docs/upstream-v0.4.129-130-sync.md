# 上游 Pojun v0.4.129 / v0.4.130 同步记录

日期：2026-12-04
上游版本：v0.4.129（2026-12-03）、v0.4.130（2026-12-04）
KAIYANG 基线：`feat/sandbox-countermeasures`

## 已同步

### v0.4.129 · OAST 带外回调检测

- `port_oast/`：HTTP 回调监听、60 比特 token、TTL/限速、loopback 硬校验、正文截断。
- `db/oast.go` + `db/schema.sql`：`oast_tokens` / `oast_interactions`，两处幂等 DDL 同步。
- `agent/tools_oast.go`：`oast_token` / `oast_poll`，注册到 worker / mainagent / planner / pentest。
- `server/oast_hook.go`：回调命中自动生成 `pending` 发现草稿（同 token 幂等）。
- `server/manager.go` / `server/server.go`：按 `config.json` 的 `oast` 段启动监听并注入工具层；默认关闭。
- 传输层复用现有出口，不影响 bwrap 沙箱、host lane、代理池与流量录制。

### v0.4.130 · 宿主环境空集合修复

- `server/hostenv_api.go`：`started/skipped` 空切片回 `[]`，不再序列化成 `null`。
- `server/hostenv_fix.go`：初始化改为空切片。
- `web/.../system/hostenv/page.tsx`：`?? []` 防御旧版后端。

## 未同步（与既有产品决策一致）

| 项 | 理由 |
|---|---|
| 透明代理转发（v0.4.129 #120） | Linux iptables REDIRECT + DNS 强截，与现有 mihomo/SSH 跳板/代理池重叠；平台跨 Windows/macOS 部署，收益低于复杂度 |
| 出站白名单 egress-guard（#121/#135） | 独立 Docker override，非默认部署；现有严格出口/代理池已覆盖主要场景 |
| rea 逆向三技能（#124） | 与现有 binary-mobile-reversing / code-audit 技能重叠，先做去重再评估 |
| v0.4.130 install.sh 预检/工具链分组 | KAIYANG `install.sh` 已按自身部署形态重写（bwrap、systemd 加固、镜像源），整体替换会引入回归；仅同步与运行期相关的后端修复 |

## 验证

- `go build ./...`、`go vet ./...` 通过。
- `go test -p 1 ./...`（隔离 PostgreSQL 16）通过。
- 前端 `tsc --noEmit`、`NEXT_EXPORT=1 next build` 通过。
- `port_oast` 单测覆盖 token 铸造/过期/限速/回调落库/幂等建表。
