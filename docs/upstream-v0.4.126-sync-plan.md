# 上游 v0.4.124–v0.4.126 同步记录

基线：KAIYANG `v0.3.0`（已同步 Pojun v0.4.123）。
本次目标：Pojun 作为主上游跟进 v0.4.124–v0.4.126；artex-ld v0.2.3 与 AntiFox v2.1.0 只取必要 bug/安全修复。

## Pojun v0.4.124–v0.4.126

| 能力 | 状态 | 落点 |
|---|---|---|
| OPSEC P0：工具 UA 统一、扫描器时序收敛、PoC 载荷卫生 | 已同步 | `agent/ops_tails.go`、`agent/poc_scaffold.go`、`agent/prompt_chain.go` |
| 工作区密钥文件删除保护（jwt.key/vault.key/data/tls） | 已同步 | `server/workspace.go` |
| 代理池/录制代理韧性：熔断保留、URL 规范化、端口顺延、启动失败回退 | 已同步 | `traffic/`、`server/manager.go`、`server/proxypool_*`、`server/recorder_guard.go` |
| 升级链：Range 续传、退避重试、镜像白名单、GitHub token 复用 | 已同步 | `selfupdate/`、`server/update.go`、`hostd/`、`install.sh` |
| hostd 进程组取消、macOS PATH 补充 | 已同步 | `hostd/proc_*`、`hosttools/hosttools.go` |
| 任务/目标文本 64 KiB、分页 clamp 500 | 已同步 | `server/server.go`（`validateTaskText`）、`db/commands.go` |
| findings 收尾「缺少详细报告」误报 | 已同步 | `db.FindingsMissingReport`、`server/engine.go` |
| 超时任务重启 | 已同步 | `server/task_restart.go`、`POST /api/tasks/{id}/restart` |
| 批量建任务 / 侧栏态势 / 详情聚合 | 已同步 | `server/tasks_batch.go`、`server/sidebar_status.go`、`server/dto.go` |
| 峰谷价调度与重启自动恢复 | 已同步 | `server/task_scheduler.go`、`tasks.peak_hold` |
| 规划纠偏 Plan Review | 已同步 | `server/plan_review.go`、`agent/tools_plan.go`、planreview agent |
| WebShell 台账 | 已同步 | `server/webshell_*.go`、`/system/webshells` |
| 原生 C2（HTTP Beacon，人工审批） | 已同步 | `c2/`、`server/c2_native_*.go`、`/system/c2` |
| Payload Lab | 已同步 | `payload/`、`server/payload_lab.go`、`/system/payload-lab` |
| LLM 额度卡片（14 模板） | 已同步 | `llmquota/`、`server/llm_quota.go`、LLM 页「额度」 |
| 独立提示词三态 / 65535 上限 | 已同步 | `agent_profile_prompts`、`server/llm_prompt_override.go` |
| AI 环境修复 hostfix | 已同步 | `agent/tools_hostenv.go`、`server/hostenv_fix.go`、hostenv 页 |
| 帮助页 | 已同步 | `web/.../help`、侧栏「系统 → 帮助」 |
| 资产测绘官方 MCP 预设（Quake/Censys/ZoomEye） | 已同步 | `server/mcp_presets.go`、MCP 页 |
| 7 个场景技能 + 12 个 KB 包 | 已同步 | `skills/` |
| 全链路页重构 / 应用内确认框 / 静态产物契约 | 未同步 | 纯前端重构，不影响后端能力与安全；后续独立批次 |
| ACME hostd 防火墙租约 | 未同步 | 需 hostd 权限与真机回归，独立批次 |

## artex-ld v0.2.3

- 压缩截断/思考型模型空正文：KAIYANG 已有 65536 预算与分组；本次补「截断重试 + 预算阶梯 65536→131072→262144 + 单次超时 + 批次尾保护」，比上游 1500 起步更适配现有实测。
- 范围校验四漏洞：KAIYANG 已有 `autoScopeAllowed` 基线/归属校验，本次补 `WebFetch` 统一检查；`/dev/tcp` 与 `currentScopeMatcher` 依赖 artex-ld 的 scopetext/Guard 架构，KAIYANG 无对应模块，未凭空移植（现有基线校验已覆盖「自动登记不得扩大范围」的主路径）。
- 子进程环境继承：KAIYANG 启动即 `ScrubSensitiveEnv`，本次补 `ARTEX_`/`ZCODE_`/`KAIYANG_` 前缀过滤与测试。
- 去标识化：新代码统一 `KAIYANG` 品牌与 `/opt/kaiyang` 路径，不批量改历史文档。

## AntiFox v2.1.0

| 修复 | 状态 |
|---|---|
| LLM Retry-After（秒/HTTP-date）+ equal jitter | 已同步（`agent/retryhint.go`、`server/task_llm.go`） |
| 流式 Accept 追加 `application/json` | 已同步（`agent/provider.go` transport） |
| 429/限流秒级退避 | 已同步 |
| goals 无 profile 回退 | KAIYANG 已有，无需改 |
| 鉴权/限流/首登改密 | KAIYANG 已有，无需改 |
| MCP Env 凭据脱敏/更新保留、host-exec 管理员门控 | 已补（`server/mcp_secrets.go`、`server/platform_tools.go`） |
| 项目知识上传 | 通用知识库上传已有；GBK 归一化与抽取超时已补，独立 project-docs 草稿未移植 |

## 验证

- `go build ./...`、`go vet ./...`
- 前端 `npx tsc --noEmit` + `NEXT_EXPORT=1 next build`
- 目标包单测；真 PostgreSQL 全量测试由 CI（GitHub Actions）执行
- 密钥扫描：新增代码无真实凭据；MCP/额度/WebShell/C2 均只存 vault 引用或哈希
