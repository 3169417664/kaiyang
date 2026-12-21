# 上游 Pojun v0.4.131–v0.4.145 差异分析（KAIYANG main）

> **状态：2026-12-21 已完成同步**（后端、五语 i18n、POJUN 控制台 UI 移植、安装器增强；详见 `CHANGELOG.md [Unreleased]`）。以下保留为同步前基线分析。

> 日期：2026-12-21
> 上游仓库：`https://github.com/chu0119/Pojun`，最新 tag **v0.4.145**（2026-12-19/20）
> KAIYANG 基线：`main` 上次完整同步为上游 v0.4.130（2026-12-04），落后 **15 个版本**
> 方法：上游 v0.4.130..v0.4.145 逐文件 diff / CHANGELOG / 新增路由与 DB 字段，对照 KAIYANG 现有代码逐项核实。
> 说明：仅列「上游有、KAIYANG 缺」的功能；KAIYANG 自有的 suo5、每任务 MITM、C2 通道/Adaptix、RBAC、中文报告交付、拓扑等不在本文范围。

---

## 0. 结论摘要

1. **差距大头是五大块**：范围控制 S 系列（v0.4.134 + v0.4.140）、管理面加固 / TOTP 2FA（v0.4.135）、多语言 i18n（v0.4.138/144）、控制台 UI 换血（v0.4.136/144）、Agent 产出/省 token 批次（v0.4.133/141/142/143/144/145）。
2. **KAIYANG 仍保留了上游已修复的若干真实缺陷**：
   - `parseTarget` 未截断全角括号，中文目标会生成错误 host 资产（v0.4.131）。
   - 报告资产附录按 `QueryByType` 取全局资产，多任务下数字串味；单漏洞报告名仍为「编号+日期」（v0.4.131）。
   - `node_detail` / planner 提示仍引用不存在的 `asset_neighbors` 工具（v0.4.141）。
   - `selfupdate` 缺 `checkerForURL`，镜像下载仍可能被 GitHub-only 校验误拒（v0.4.140）。
   - `http_request` 无 429/503/504 重试；`list_findings` 仍一次返回 500 条；`node_detail` 仍整包回灌 payload。
   - `plannerRoundTimeout` 仍为 15 分钟（上游 20 分钟）；`toolOpsecGuidance` 仍写死 sqlmap `--delay=1`，与同文件「不要默认加 --delay=1」矛盾。
3. **依赖差距**：上游已将背靠的 Norma 升级到 `v0.4.7-pojun.1`（`SchemasForTools` / MCP instructions / 原生搜索）并新增 `boombuler/barcode` 等；KAIYANG 仍以 `third_party/norma` vendored 旧基线运行。上游 `go.mod` 的 go 指令已到 `1.26.11`，KAIYANG 为 `1.26.3`。
4. **历史未移植项**（v0.4.127–v0.4.130 就已缺）：`opsec/` 执行器身份层、`llmpresets/` 厂商预设层、`honeyguard/`、`egress-guard/`、透明代理、rea 三技能、安装器重构。其中 honeyguard / egress-guard / 透明代理此前已有「暂不同步」的产品决策记录，其余需按需评估。

---

## 1. 安全与授权边界

| 能力 | 上游版本 | 上游实现位置 | KAIYANG 现状 |
|---|---|---|---|
| 范围状态模型：`task_scope.state` 四态（approved/pending/coverage/rejected），Agent 新申请一律 pending，人工批准/拒绝（`POST /api/tasks/{id}/scope/{sid}/approve|reject`） | v0.4.134 | `db/task_scope.go`、`db/schema.sql`、`server/server.go` | ❌ 缺失。KAIYANG 只有 ARTEX 0.4.8 的 `pending_scope`（被动发现网段的 /24 登记），不是同一套授权状态机 |
| 公司范围审批 `company_scope.state` + 批准后同事务重算归属 | v0.4.134 | `db/company_scope.go`、`db/companies.go`、`server/companies` 路由 | ❌ 缺失 |
| 自动扩范围收紧：仅已批准基线内允许；拒绝公共后缀与过宽网段（公网 IPv4 ≥/16、私网 ≥/8、IPv6 ≥/32） | v0.4.134 | `db/task_scope.go`（AddAgentScope）、`agent/scope_s0_test.go` | ❌ 缺失（现有 AddAgentScope 无这些校验） |
| 请求前硬拦截：`http_request` / `session_login` 发送前判 `ScopeAllowsHost`，越界返回 `[scope_blocked]`，查询失败 fail-closed | v0.4.134 | `agent/tools_http.go`（`targetScopeError`） | ❌ 缺失 |
| 写回与入库收紧：`scopeGuardError` 硬守卫；`insert_assets`/`add_intent` 写前过闸；越界资产进隔离区 `task_asset_quarantine`（不挂任务） | v0.4.134 | `agent/scope_assets.go`、`db/task_asset_quarantine.go`、`agent/tools_insert.go` | ⚠️ 仅部分：有 `scopeGuardError`（软守卫），无资产隔离区与写前范围判定 |
| 越界台账 `scope_violations` + `GET /api/tasks/{id}/scope-violations` + graph_overview 提醒 | v0.4.134 | `db/scope_violations.go`、`server/server.go` | ❌ 缺失 |
| Agent 自主审批 `scope_auto_approve` 三档（off/covered/all，默认 all）+ 两个工具 `list_task_scope` / `remove_task_scope` + 存量 pending 收口 | v0.4.140 | `db/task_scope.go`、`agent/tools_insert.go`、`server/server.go` | ❌ 缺失 |
| 管理面加固：Host 白名单（精确/通配/IP/CIDR，回环例外仅 `/api/health`） | v0.4.135 | `server/admin_hosts.go`、`server/admin_guard.go` | ❌ 缺失 |
| 路径前缀 basePath（构建期哨兵 `__PJ_BASE__` + Go 服务期替换 + CI 门禁） | v0.4.135 | `server/admin_prefix.go`、`web/src/lib/base-path.ts`、`scripts/check-admin-base-path.sh` | ❌ 缺失 |
| TOTP 第二因子：5 分钟挑战票据、±1 时间窗、防重放、10 枚恢复码、启用/重绑/关闭、MFA 状态文件、破窗命令 `reset-admin-mfa` / `--clear-totp` | v0.4.135 | `server/totp.go`、`server/mfa_api.go`、`server/mfa_challenge.go`、`cmd/pojun-maint` | ❌ 缺失（KAIYANG `agent/totp.go` 只是任务凭据池的 TOTP 生成器，不是管理端 MFA） |
| 监听地址与 TLS 解耦：off 模式可改地址、保存前试绑、`reset_https_addr` | v0.4.135 | `server/tls_api.go`、`tlsmgr/sniff.go` | ❌ 缺失 |
| 工作区密钥面：`initial-admin-password.txt`、`gh.env` 等按密钥文件拦截读写下载删除 | v0.4.135 | `server/workspace.go` | ⚠️ 部分：KAIYANG 已保护 `jwt.key` / `vault.key` / `.env` / `config.json` / `id_rsa` / `*.pem|key|p12|pfx`，缺 `initial-admin-password.txt`、`gh.env` |
| 出口失败关闭：代理池已配置且全部不可用时，无论是否严格出口都 fail-closed；移除 `proxypool_auto_local` 本机 Clash 自动接管 | v0.4.134 | `server/proxypool_local.go`、`server/task_egress.go`、`traffic/traffic.go` | ⚠️ 部分：KAIYANG 仅在「严格出口」开启时阻止直连，且仍有 `proxypool_auto_local` 自动接管 |
| 代理池本机检测修复：纳入平台 mihomo mixed-port、增加 `listening` 字段区分「端口没开/在听但出不去」、内核端口持久化复用、Clash 订阅错误持久提示与回退 | v0.4.132 | `server/proxypool_local.go`、`server/proxypool_mihomo.go`、`mihomo/mihomo.go` | ❌ 缺失（KAIYANG `localProxyCandidate` 无 `listening`，未纳入 mihomo 实时端口） |
| 健康检查出口 IP 解析支持 IPv4/IPv6/JSON | v0.4.134 | `server/egress_public.go` 等 | ❌ 缺失（待核对，KAIYANG 仍以纯文本 ipify 为主） |
| `ParseScopeInput` 对 kind=ip 接受 /32、/128 同义主机掩码 | v0.4.134 | `db/task_scope.go` | ❌ 缺失 |

---

## 2. Agent 能力、产出纪律与调用链

| 能力 | 上游版本 | 上游实现位置 | KAIYANG 现状 |
|---|---|---|---|
| `goal_coverage`：从目标文本确定性提取点名漏洞模块，对照已覆盖清单在每轮规划输入列出缺口 | v0.4.144 | `agent/goal_coverage.go`、`agent/planner.go` | ❌ 缺失 |
| 预算临期双角色 nudge：任务最后 1/4 墙钟（窗口 2–15 分钟）给 planner/worker 注入收尾提示 | v0.4.143/144 | `agent/taskclock.go`、`agent/planner.go`、`agent/worker.go` | ❌ 缺失（KAIYANG planner 提示只有静态「最后 1/4 时间预算」文字） |
| planner 提示词瘦身（8645→3829 字符，25 项行为锚点保留） | v0.4.143 | `agent/planner.go` | ❌ 缺失（KAIYANG planner 提示体量仍大） |
| 弱键合并候选回执给模型：report_finding 命中同端点/参数/类别弱键时把候选 finding_id 返回给模型核对 | v0.4.143 | `agent/tools.go`、`agent/finding_weakkey_test.go` | ❌ 缺失。DB 层 `FindingMergeCandidates` 已存在，但未接入 report_finding 回执 |
| 约束变更运行时同步：set_constraints / 人类增删改约束后立即唤醒 planner，并广播给任务所有运行中 worker | v0.4.145 | `server/constraints_api.go`、`server/engine.go`、`agent/tools.go` | ❌ 缺失（KAIYANG 注释明确「不通知 planner，下一轮自然读库生效」） |
| 人工结束任务 `POST /api/tasks/{id}/finish`（目标未达成落 timeout，跳过终局 planner 轮） | v0.4.145 | `server/task_finish.go`、`server/engine_timeout.go`、`server/autopilot.go` | ❌ 缺失 |
| goals 约束抽取提示修正：「禁止 DoS」不得抽成对整站 deny | v0.4.145 | `agent/goals.go` | ❌ 缺失（KAIYANG goals.go 为旧版提示） |
| reporter 单轮输出下限 16K（防思考型模型 JSON 截断死循环） | v0.4.145 | `agent/reporter_max_tokens.go`、`agent/provider.go` | ❌ 缺失 |
| Windows 宿主 shell 纪律：PowerShell 语法提示 + 禁止递归搜索宿主磁盘 | v0.4.145 | `agent/shell_environment.go`、`agent/worker.go` | ❌ 缺失（KAIYANG 开发/部分部署在 Windows，此项收益高） |
| `logTestConnection` 2xx 成功响应不写服务端日志 | v0.4.145 | `agent/chat_task.go` | ❌ 缺失 |
| idle-stop prevent 态放行只读上下文工具白名单（避免盲收，含 8 个任务级只读工具） | v0.4.141/144 | `agent/idlestop.go` | ❌ 缺失（KAIYANG prevent 态会拦截全部非写回工具） |
| 扫描器限速放宽到均衡档（ffuf `-t30 -rate50`、nuclei `-rate-limit 50`、ferox 50、gobuster `--delay 100ms`）+ 高价值路径手测清单 + 删除幻影工具 `asset_neighbors` | v0.4.141 | `agent/ops_tails.go`、`agent/planner.go`、`agent/tools.go` | ❌ 缺失（KAIYANG 仍 `-t 10 -rate 30`、无高价值路径清单，且 `node_detail` / planner 仍引用 `asset_neighbors`） |
| 派发上限动态化：add_intent 单轮上限按空闲 worker 推导，夹在队列空位与硬上限 16 之间；节流文案修正 | v0.4.133/131 | `agent/tools.go`（`intentRoundAddCapFor`） | ❌ 缺失（KAIYANG `intentRoundAddCap` 固定 0/1/3，高 worker 数填不满） |
| `http_request` 429/503/504 退避重试（最多 2 次、Retry-After ≤8s、只重放可重放请求、返回 attempts） | v0.4.133 | `agent/tools_http.go` | ❌ 缺失 |
| v0.4.127 扫描产出纪律：预计 >90 秒的扫描一律 `job_start` 后台；planner 无命中核对（时长/请求数/退出码/字典覆盖度）；前提核对不过度早停；同轮矩阵补类上限 2 条 | v0.4.127 | `agent/ops_tails.go` | ❌ 大部分缺失（KAIYANG 有零散原则但缺上述硬约束，且 `toolOpsecGuidance` 仍写 `sqlmap --threads=1 --delay=1`） |
| 执行器身份治理 `opsec/`：命令改写注入统一 UA（nuclei/ffuf/katana/arjun/sqlmap/nmap/gobuster/feroxbuster/dalfox）、curl/sqlmap 环境文件、原生 HTTP 浏览器头兜底、子进程凭据剥离 `ScrubEnv`/`ScrubCredentials`、回滚开关 | v0.4.128 | `opsec/opsec.go`、`guard/guard.go`、`agent/tools_http.go`、`agent/worker.go` | ❌ 缺失（KAIYANG 只有 `FilterSensitiveEnv` 黑名单；无 `opsec/` 包） |
| 能力契约测试（锁定扫描/技能路由/执行面/覆盖矩阵关键能力词） | v0.4.139 | `agent/capability_contract_test.go` | ❌ 缺失 |
| 工具注册守卫测试（每个内置工具必须有 desc/schema 等） | v0.4.139 | `agent/tools_registration_test.go` | ❌ 缺失 |

---

## 3. LLM 接入与省 token

| 能力 | 上游版本 | 上游实现位置 | KAIYANG 现状 |
|---|---|---|---|
| 历史 thinking 剥离开关 `strip_history_thinking`（anthropic 格式 transport 层剥离；DB 列 + profile 装配 + testLLM + DTO + 前端开关） | v0.4.142 | `agent/provider.go`、`db/config.go`、`db/schema.sql`、`web/.../system/llm` | ❌ 缺失 |
| 图谱元工具返回体裁剪：`node_detail` 单串 >6KB rune 安全截断（带完整字节数标记） | v0.4.142 | `agent/payload_clip.go`、`agent/tools.go` | ❌ 缺失 |
| `list_findings` 分页化：默认 20 + `limit`(≤200)/`before` + `has_more`/`next_before`（返回对象而非全量数组） | v0.4.142 | `agent/tools.go` | ❌ 缺失（KAIYANG 一次返回 500 条数组） |
| 压缩窗口按模型解析：DeepSeek V4 Flash 显式 1M 也封顶 256K；Claude/GPT/Gemini/Minimax 保守默认；显式配置优先 | v0.4.133 | `agent/provider.go` | ❌ 缺失（KAIYANG 默认 1000K，仅简单夹在 32K–1M） |
| `llmpresets` 厂商预设/模型元数据层 + `/api/llm/presets`、`/api/llm/model-meta` 路由 | upstream v0.4.130 已有 | `llmpresets/`、`server/llm_presets_api.go` | ❌ 缺失整个 Go 包与路由（KAIYANG 仅前端静态模板） |
| `opencode-go` 预设预填 `context_window_k=96` + `strip_history_thinking=true` | v0.4.142 | `llmpresets/presets.json` | ❌ 缺失 |
| DeepSeek 原生搜索接口：直连 `POST {base}/v1/tools/search`，独立搜索凭据 `web_search_base_url` / `web_search_api_key`，不消耗模型调用 | v0.4.139 | `agent/worker.go`、`server/manager.go`、`server/server.go` | ❌ 缺失（KAIYANG 仍走 Anthropic 兼容 messages server tool，每次搜索消耗一次模型调用） |
| Norma 升级至 `v0.4.7-pojun.1`（SchemasForTools / MCP instructions / 原生搜索合并） | v0.4.132–139 | `go.mod` | ⚠️ 落后（vendored `third_party/norma` 基于旧版） |

---

## 4. 稳定性与运维

| 能力 | 上游版本 | 上游实现位置 | KAIYANG 现状 |
|---|---|---|---|
| 目标连续不可达熔断：15 分钟窗口全部连接失败且零成功 → 告警 + 自动暂停；5/15/30/60/120 分钟退避自动恢复；手动接管重置 | v0.4.137 | `server/egress_breaker.go`、`server/egress_resume.go`、`agent/cancelcause.go` | ❌ 缺失 |
| 规划轮墙钟 15→20 分钟 | v0.4.137 | `server/engine.go` | ❌ 缺失（KAIYANG `plannerRoundTimeout = 15 * time.Minute`） |
| 规划失败可见性：规划轮超时/出错写入任务活动流 | v0.4.137 | `server/engine.go` | ❌ 缺失 |
| 通知历史 90 天保留（每 24h 清理终态投递与无引用事件） | v0.4.137 | `db/notification.go`、`server/notifier.go` | ❌ 缺失 |
| 任务列表请求序号防竞态 + 偏好水合门控 + 操作列宽度调整 | v0.4.145 | `web/.../function/tasks/page.tsx` | ❌ 缺失 |
| selfupdate 镜像下载校验统一 `checkerForURL`（修复非 GitHub 镜像被误拒） | v0.4.140 | `selfupdate/mirror.go`、`selfupdate/resume.go` | ❌ 缺失（KAIYANG 无 `checkerForURL`） |
| 证据展开可读性：去掉 max-h 内滚动/行数截断，长行换行，JSON 转义换行展开（`evidence-format.ts`） | v0.4.132 | `web/src/lib/evidence-format.ts`、`evidence-view.tsx` | ❌ 缺失（KAIYANG `evidence-view.tsx` 仍 `max-h-72`、JSON 截 12 行） |
| 报告单漏洞文件名带编号与漏洞名（安全化 + RFC 5987） | v0.4.131 | `server/report_export.go`（`findingDocName`） | ❌ 缺失（仍 `pojun-finding-<id>-<日期>.docx`） |
| 任务报告资产附录/计数按任务取数 `QueryByTask`（修复多任务串资产） | v0.4.131 | `server/report_export.go` | ❌ 缺失（KAIYANG 仍 `QueryByType`） |
| `parseTarget` 全角括号污染主机名修复（`hostToken`） | v0.4.131 | `server/server.go` | ❌ 缺失（无 `hostToken`） |
| 任务详情发现 tab 等级筛选 + 悬浮详情 | v0.4.131 | `web/.../findings-tab.tsx` | ❌ 缺失 |
| 资源占用快照 API（`resource/usage.go`） | （顶部状态栏配套） | `resource/usage.go` | ✅ 已有等价实现（KAIYANG `sysres/` + `GET /api/system-resources`） |

---

## 5. UI / 多语言 / 新接口

| 能力 | 上游版本 | 上游实现位置 | KAIYANG 现状 |
|---|---|---|---|
| 五语 i18n（中/英/俄/日/韩）：自研 locale context、五语字典、`scripts/sync-i18n.mjs` / `i18n-check.mjs`、CI 键集门禁 | v0.4.138/144 | `i18n/`、`web/src/lib/i18n/`、`scripts/` | ❌ 缺失 |
| 后端消息目录与 `writeErrT` 边界、`ui_locale` 播种/对账/服务端补 cookie | v0.4.138/139 | `i18n/i18n.go`、`server/writeerr_i18n.go`、`server/ui_locale.go` | ❌ 缺失 |
| 首装语言选择 + 安装器五语化 + config.json 注入 `ui.locale` | v0.4.138/139 | `install.sh`、`config/config.go` | ❌ 缺失 |
| 控制台「战情指挥台」换血：五域 rail 导航、品牌 token/console.css、顶部 CPU/内存/磁盘/运行时长状态栏、常驻出口横幅、任务详情 Tab 三组收敛 | v0.4.136 | `web/src/styles/console.css`、`components/console/`、`page-header.tsx`、`stat-hero.tsx` | ❌ 缺失 |
| 设置页 8 分区 + 吸顶锚点导航 +「显示高级设置」开关 | v0.4.139 | `web/.../system/settings/page.tsx` | ❌ 缺失 |
| 缺页面补齐：自主推进事件时间线（`GET /api/tasks/{id}/autopilot/events`）、范围越界卡片、守卫审计面板、资产企业视图「重新归属」、任务列表「自主」徽章、TaskDTO `autopilot` 字段 | v0.4.144 | `server/server.go`、`server/dto.go`、`web/...` | ⚠️ 部分：KAIYANG 已有 `autopilot_events` 表与 DB 读写函数，但无 API 路由/页面；TaskDTO 无 autopilot 字段；其余 scope/guard 卡片随 S 系列缺失 |
| 设置页「自主推进与派发节流」卡片（autopilot 6 键） | v0.4.144 | `web/.../settings/page.tsx` | ❌ 缺失（后端设置键已存在） |
| FOFA MCP 图形化配置：`POST /api/mcp/fofa/test`、`FOFA_BASE_URL` / `FOFA_KEYS` 多 Key 轮换、抽屉配置卡 | v0.4.141 | `server/fofa_probe.go`、`mcp-servers/fofa/fofa.py` | ❌ 缺失（KAIYANG fofa.py 仍只有 FOFA_KEY + FOFA_KEY_BACKUP/BACKUP2，base URL 固定官方） |
| 公开版角标 / 五语 README / 130 张截图 | v0.4.139/141 | `web`、`screenshots/`、`README.*` | ❌ 缺失（非功能项，按需） |
| 扫描指引高价值路径清单（swagger/openapi/actuator/.git/HEAD/backup.zip 等） | v0.4.139 | `agent/ops_tails.go` | ❌ 缺失（见 §2） |

---

## 6. 上游 v0.4.127–v0.4.130 早已存在但 KAIYANG 未移植的项

| 能力 | 上游版本 | KAIYANG 状态 | 备注 |
|---|---|---|---|
| `opsec/` 执行器身份层 | v0.4.128 | ❌ 缺失 | 见 §2；`docs/upstream-v0.4.128-review.md` 曾建议立即移植但未落地 |
| `llmpresets/` 厂商预设与模型元数据 | 早于 v0.4.130 | ❌ 缺失 | 见 §3 |
| `honeyguard/` 蜜罐反制防护（规则引擎 + untrusted 隔离目录 + git 消毒 + 容器加固） | v0.4.129 | ❌ 缺包 | **产品路线差异**：KAIYANG CHANGELOG 0.4.2 明确改为 ARTEX 0.4.8 的 `honeydetect` 静态签名方案并移除自研 Honeyguard；是否回补需评估 |
| `egress-guard/` 出站流量白名单（Docker + dnsmasq/ipset） | v0.4.129 | ❌ 缺包 | `docs/upstream-v0.4.129-130-sync.md` 已记录暂不同步 |
| 透明代理转发 tproxy | v0.4.129 | ❌ 缺失 | 已记录暂不同步 |
| rea 逆向三技能 | v0.4.129 | ❌ 缺失 | 已记录暂不同步（与现有逆向技能去重后评估） |
| 安装器重构：装机预检、工具链分组、apt 源故障切换、ufw/firewalld 提示 | v0.4.130/139 | ❌ 缺失 | KAIYANG install.sh 已按自身部署形态重写，需单独评估 |
| 五语 README | v0.4.138+ | ❌ 缺失 | 文档 |

---

## 7. 建议同步优先级

### P0 — 安全边界 / 线上稳定性（建议优先排期）

1. **范围控制 S0–S2a**（v0.4.134）：`task_scope.state` / `company_scope.state` / 请求前 `ScopeAllowsHost` 硬拦截 / 资产隔离区 / 越界台账 + 页面。涉及 `db/schema.sql`（§FUSION 追加）、`db/task_scope.go`、`agent/tools_http.go`、`agent/tools_insert.go`、`server` 路由与前端。
2. **Agent 自主审批 `scope_auto_approve`**（v0.4.140）：三档策略 + `list_task_scope`/`remove_task_scope` + 工具注册（PlannerTools/WorkerTools/MainAgentTools/BuiltinToolSeeds）。
3. **管理面加固**（v0.4.135）：Host 白名单、路径前缀、TOTP 2FA、监听地址/TLS 解耦、工作区密钥面补全、破窗命令。注意 KAIYANG 已有 HttpOnly Cookie 与 RBAC，要按自身认证体系适配而非照搬公式。
4. **出口 fail-closed + 移除 auto_local + 代理池本机检测**（v0.4.134/132）。
5. **不可达熔断 + 退避恢复 + 规划墙钟 20min + 规划失败可见性 + 通知 90 天保留**（v0.4.137）。
6. **低成本高收益修复**：`http_request` 429/503/504 重试（v0.4.133）、Windows PowerShell 纪律（v0.4.145）、reporter 16K 下限（v0.4.145）、`finish` 接口与约束运行时同步（v0.4.145）、`parseTarget` hostToken、报告按任务取资产 & 文件名、selfupdate `checkerForURL`（v0.4.131/140）。

### P1 — Agent 产出与省 token

- 省 token 三件套：`strip_history_thinking`、`node_detail` 6KB 裁剪、`list_findings` 分页（v0.4.142）
- 按模型解析压缩窗口 + 接入 `llmpresets` / opencode-go 96K（v0.4.133/142）
- `goal_coverage` + 预算临期双角色 nudge（v0.4.144）
- planner 提示词瘦身、弱键合并候选回执、idle-stop 只读白名单（v0.4.143/144）
- 扫描纪律 127/141 修正 + `opsec` 身份层 + 幻影 `asset_neighbors` 清理 + 能力契约测试（v0.4.127/128/139/141）
- add_intent 动态派发上限（v0.4.133）
- DeepSeek 原生搜索接口（v0.4.139，依赖 Norma 升级评估）

### P2 — 体验 / 国际化 / 页面补齐

- 五语 i18n（v0.4.138/144）
- 控制台 UI 换血 / 设置页分区（v0.4.136/139）
- 发现页等级筛选 / 证据可读性（v0.4.131/132）
- autopilot 事件 API/页面、TaskDTO autopilot、设置页自主推进卡片（v0.4.144）
- FOFA MCP 图形化配置与测试（v0.4.141）
- 任务列表竞态修复（v0.4.145）

### P3 — 已记录暂不同步 / 需产品评估

- honeyguard、egress-guard、透明代理、rea 三技能、安装器重构、公开版角标与五语 README。

---

## 8. 同步时的关键约束（来自 AGENTS.md）

- 分支：从 `develop`/`main` 切 `feature/*`，一个 PR 只做一个模块/阶段子项。
- DB 迁移只追加 `§FUSION-*` 段；CHECK 变更用 DO 块；一次性迁移必须带 settings flag。
- 新增领域工具必须同时注册到 `PlannerTools` / `WorkerTools` / `MainAgentTools` / `BuiltinToolSeeds`。
- 新增路由必须补 `server/rbac_enforce.go` 的 `permissionForRequest` 映射。
- 提示词只替换模板正文，Pojun 红队硬尾由代码追加；提示词改动随 `SeedPromptVersioned` 自动下发。
- 环境变量保留 `POJUN_*` 兼容，新变量用 `KAIYANG_*` 并提供回退。
- 测试要求：`go build ./...`、`go vet ./...`、真 PG `go test -p 1 ./... -count=1`、前端 `npx tsc --noEmit` 与 `NEXT_EXPORT=1 npx next build`。

---

## 9. 核对过的 KAIYANG 侧关键文件

`db/task_scope.go`、`db/pending_scope.go`、`server/proxypool_local.go`、`server/constraints_api.go`、`server/server.go`、`server/report_export.go`、`agent/tools.go`、`agent/tools_http.go`、`agent/idlestop.go`、`agent/ops_tails.go`、`agent/goals.go`、`agent/planner.go`、`agent/provider.go`、`selfupdate/mirror.go`、`web/src/app/(main)/system/settings/page.tsx`、`web/src/app/(main)/function/tasks/detail/_tabs/findings-tab.tsx`、`web/src/components/evidence-view.tsx`、`db/finding_keys.go`、`db/autopilot.go`。
