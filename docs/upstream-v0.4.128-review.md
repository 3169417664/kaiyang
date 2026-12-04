# 上游 Pojun v0.4.127 / v0.4.128 研判与 KAIYANG 采纳建议

> 日期：2026-12-04
> 分支：`feat/sandbox-upstream`（基线 `main` 已同步至社区版 v0.4.126）
> 方法：GitHub tag / compare / release notes + 本地 v0.4.128 源码逐文件核对
> 范围声明：本文只使用公开仓库信息与公开产品说明文档；不包含、不复制商业版源码；
> 不记录任何凭据。商业版能力描述均来自厂商公开说明，属于**厂商声明**，不是独立验证结论。
> 目的：为 KAIYANG 的采纳排序提供依据，不修改任何业务代码。
>
> 2026-12-04 状态更新：KAIYANG `feat/sandbox-countermeasures` 已实现并验证 bubblewrap 执行沙箱；
> 本文 §4.1 中“暂缓未实施”是研判时状态，以 `docs/testing/sandbox-validation-20261204.md` 为准。

---

## 0. 结论摘要

1. **v0.4.127 是“产出纪律”补丁，v0.4.128 是“身份治理执行器”基础层。** 两者都不含执行沙箱。
2. 真正与当前沙箱改造强相关的是 **v0.4.129**（蜜罐防线 honeyguard / 隔离目录 / git 消毒 /
   出站白名单 / 透明代理）。它晚于本次点名范围，但**不纳入研判会导致重复造轮子**，故在
   §4 单独评估，并明确标注“超出点名范围”。
3. **上游最新 tag 实际是 v0.4.130（2026-12-03），不是 v0.4.128。** v0.4.129 是社区贡献五批
   合入（含蜜罐防线、OAST、透明代理、出站白名单、rea 技能）；v0.4.130 仅是一键安装链路修复。
4. KAIYANG 当前存在两处可直接验证的落后：
   - `go.mod` 仍钉 `go-mitmproxy v1.9.2`，而 v0.4.127 已修到 **v1.9.5**（socks5 上游拨号失败
     时库内 nil conn panic，导致代理熔断计数恒 0、坏代理永不熔断）。
   - `agent/ops_tails.go` 仍把 sqlmap `--delay=1` 写成硬性必带，而 v0.4.127 已明确
     **默认不加 `--delay`**（会把 time-based blind 取数拖到小时级）。
5. Top 5 采纳项见 §3；明确不做的项见 §3.3 与附录 B。

---

## 1. v0.4.127 / v0.4.128 变更清单

### 1.1 版本坐标

| Tag | 发布日期（UTC） | Release commit | 说明 |
|---|---|---|---|
| v0.4.126 | 2026-12-01 | — | KAIYANG 当前基线（OPSEC P0 提示词层 + 载荷卫生） |
| **v0.4.127** | 2026-12-03 04:01 | `c9eb408e` | 扫描产出退化链修复 + go-mitmproxy v1.9.5 |
| **v0.4.128** | 2026-12-03 05:31 | `c83e000a` | OPSEC 第二批：身份治理执行器层 |
| v0.4.129 | 2026-12-03 12:34 | — | 社区五批合入（honeyguard/oast/透明代理/egress-guard/rea） |
| v0.4.130 | 2026-12-03 21:43 | — | 一键安装链路修复（非能力变更） |

`compare/v0.4.126...v0.4.128` 共 6 个 commit：

| SHA | 提交 | 归属 |
|---|---|---|
| `03fa7389` | `fix(ui): 漏洞详情返回按钮回到来源任务 tab (#115/#126)` | 127 |
| `719e2bf5` | `fix(test): Server/Engine 可等待关闭，消除 TempDir 清理竞态 (#127)` | 127 |
| `64d3f692` | `fix: 扫描产出退化链修复 + go-mitmproxy v1.9.5 (#129/#128/#130)` | 127 |
| `c9eb408e` | `release: v0.4.127` | 127 |
| `722ee384` | `feat: OPSEC 第二批——身份治理执行器层（内部版 v0.10.12–15 下放）(#131)` | 128 |
| `c83e000a` | `release: v0.4.128` | 128 |

### 1.2 v0.4.127：扫描产出退化链修复

背景（release notes 原文口径）：Bash 前台默认 120 秒，而目录爆破模板配 3 万行字典按
`-rate 30` 需要 17 分钟，必然被掐；worker 拿着 2–3% 的碎片结果写“无命中”，planner 据此
放弃方向。上游称这是“实测最大产出杀手”。

| 变更 | 文件 | 要点 |
|---|---|---|
| 前台超时纪律 | `agent/ops_tails.go` (+38/−12) | 预计 >90 秒的扫描一律 `job_start` 后台跑并轮询到进程终态；先小字典（raft-small/技术栈裁剪）有信号再扩全量；超时截断结果必须标注覆盖度，不算结论 |
| sqlmap 慢扫口径修正 | 同上 | 默认只保留 `--threads=1`，**`--delay` 默认不加**；响应快可提 `--threads=3`；确需慢扫放后台 |
| planner“无命中核对” | 同上 | 收到“扫描无命中”fact 先核对时长/请求数/退出码/字典覆盖度；覆盖存疑派一次完整复核意图，不据此 retire 方向 |
| 前提核对不过度早停 | 同上 | 出现 WAF/一次工具失败/还没换过向量，都不算前提失效，必须先换一次本质不同的打法 |
| 同轮矩阵补类上限 2 条 | 同上 | 已有高价值入口（后台/上传点/注入参数）时优先打穿，不把预算摊成浅层铺面 |
| worker 成单纪律 | 同上 | 真实触发到漏洞（响应差异/回显/回连确认）必须在本意图内 `report_finding`，只写 fact 会随方向完成丢失 |
| 守门测试 | `agent/ops_tails_test.go` (+53/−3) | 4 个测试钉死：前台超时纪律 / 无命中核对 / 成单纪律 / 矩阵上限；并断言 sqlmap 模板不得硬性注入 `--delay` |
| 代理库修复 | `go.mod` / `go.sum` | `go-mitmproxy v1.9.2 → v1.9.5`：修复 socks5 上游拨号失败时库内 nil conn panic（panic 在库内部，`ProxyPoolReportFail` 拿不到事件、熔断计数恒 0、坏代理永不熔断） |
| UI 修复 | `web/src/lib/finding-navigation.ts` 等 | 漏洞详情返回按钮回到来源任务 tab；新增导航单测 |
| 测试稳定性 | `server/engine.go`、`server/server.go` 等 | Server/Engine 可等待关闭，消除 TempDir 清理竞态（多为测试改动，生产语义变化小） |

### 1.3 v0.4.128：身份治理执行器层

新增 `opsec/opsec.go`（567 行）+ `opsec_test.go`（182 行），并接线 `guard`、`agent`、`server`。
定位：v0.4.126 的提示词层是“引导”，本批是“执行器三层兜底”，模型忘带参数也不裸奔。

| 层 | 实现 | 接线点 |
|---|---|---|
| 命令改写 | `NormalizeIdentity(cmd)` 对 Bash/`shell_open` 的扫描器命令缺 UA 时注入平台统一 UA；覆盖 nuclei/ffuf/katana/arjun/sqlmap/nmap/gobuster/feroxbuster/dalfox；识别 `which/grep/pkill/rm` 不改写，识别 `sudo/env/timeout/nohup` 包装；nmap 仅 `-sC/-sV/--script` 注入；dalfox 仅请求子命令；sqlmap 不加 `--delay`；显式带 UA 原样放行；幂等 | `guard/guard.go` PreToolUse，经 `hook.UpdatedInput` 生效；审计记最终命令 |
| curl/sqlmap 环境 | 启动生成 `<data>/identity/.curlrc`（Windows 同写 `_curlrc`），子进程带 `CURL_HOME` + `SQLMAP_AGENT`；用户自定义 env 不得覆盖身份键 | `server/server.go` 启动；`agent/tools_jobs.go`、`agent/worker.go` 注入 |
| 原生 HTTP transport | `WrapBrowserHeaders` 为缺省请求补 User-Agent/Accept-Language/Sec-CH-UA 等；显式传参优先 | `agent/tools_http.go` |
| 子进程凭据剥离 | `SensitiveEnvKey` 显式键表 + `_API_KEY/_TOKEN/_PASSWORD/_SECRET/_DSN` 后缀；`ScrubEnv` 空值遮蔽、`ScrubCredentials` 整键移除；代理/CA/路径类不受影响 | `agent/worker.go`、`agent/tools_jobs.go` |
| 回滚开关 | `POJUN_IDENTITY_INJECT=off`、`POJUN_CHILD_ENV_INHERIT_ALL=1` | 环境变量 |

同一份 UA：`opsec.DefaultUserAgent` 与 `agent.DefaultTargetUserAgent` 同值，测试钉住不漂移。

### 1.4 变更文件总览（127+128，已剔除纯测试）

```
新增  opsec/opsec.go, opsec/opsec_test.go
改    agent/{worker.go, tools_http.go, tools_jobs.go, tools_ua.go, ops_tails.go}
改    guard/guard.go（+38/−4）
改    server/server.go（启动装配 identity home）
改    go.mod, go.sum（go-mitmproxy v1.9.5）
新增  web/src/lib/finding-navigation.ts（UI 修复）
```

---

## 2. 与商业版 v0.10.24 文档对照

> 依据：商业版公开说明文档 v1.0（2026-12-03，商业版 v0.10.24 / 社区版 v0.4.128）。
> 该文档第 8 行自述“商业版始终领先社区版一到两个能力代际”，能力差异经两版源码逐包比对。
> 下表把“文档声明”与“社区 tag 事实”交叉核对；凡社区已合入的，标注下放版本。

### 2.1 能力域对照

| 能力域 | 商业版（文档声明） | 社区 v0.4.128 | 本次 127/128 是否下放 | 结论 |
|---|---|---|---|---|
| 目标产物执行沙箱 | bubblewrap 一次性 mount namespace；host lane 双车道；关闭/警告/强制三档 | 无 | 否 | **商业独有** |
| git 安全垫片 | PATH 前置垫片，参数追加钩子/文件监控/凭据助手/过滤器覆盖 | 无（v0.4.129 honeyguard 提供参数级消毒，非 PATH 垫片） | 否 | 商业独有；129 为部分等价 |
| 图像/文档处理加固 | ImageMagick policy + LibreOffice 安全模式 | 无 | 否 | **商业独有** |
| OPSEC 治理中枢 | 静默/均衡/强攻三档；令牌桶、并发/时序、总预算/单主机预算；运行中切换 | 仅提示词层（v0.4.126）+ 身份注入（v0.4.128） | 否 | **商业独有** |
| 身份 Profile 全家桶 | UA/Accept/Accept-Language/客户端提示头按档位一致下发 | 基础层（v0.4.128 命令/curl/transport 兜底） | **是（基础层）** | 已下放基础层 |
| identity 基础包 | 内部编号/品牌词表/出站载体提取规则 | 无 | 否 | 商业独有 |
| 身份扫描强制阻断 | 出站载体平台标识/品牌/默认指纹直接阻断 | 无 | 否 | 商业独有 |
| 已录流量身份审计 | 任务全程流量逐请求回扫，返回规则/载体/时间窗/覆盖率 | 无端点化实现（KAIYANG 另有离线 `idscan`，见 §4.4） | 否 | 商业独有 |
| TLS 证书去品牌 | CA 与叶证书主体不暴露平台标识 | 无（KAIYANG 自签 CA 仍带 `KAIYANG` 品牌） | 否 | 商业独有 |
| 后渗透五域状态机 | 八阶段、WebShell/持久化/横向/隧道、C2 连接器、SSH/WinRM 访问面 | WebShell 台账 + 回连接收器基础 | 否 | **商业独有** |
| 专家包体系 | 签名归档、市场、权限门控、版本治理 | 无 | 否 | **商业独有** |
| 验证五件套 | 越权矩阵/JWT/CORS/GraphQL/上传解析链 + OAST | 三类程序化验证器（RCE/XSS/SSRF） | 否 | 商业独有（129 补 OAST） |
| 黑灰产打击专项 | 领域判定引擎、六域 16 文件知识库、专项 Playbook、知识写回 | 12 个 KB 知识包 | 否 | **商业独有** |
| 支付安全专项 | 只读验签探针、回调验证、三轴判定 | 无 | 否 | **商业独有** |
| 出口韧性 | 多出口健康跟踪/故障转移、SSH 跳板、分流、错误分类、抖动 | 代理池/录制代理/严格出口；v0.4.125 升级链路续传 | 否 | 商业独有；129 的出站白名单/透明代理是相邻能力 |
| 凭据保险库（完整） | 加密托管、引用下发、跳板/池 | 基础 vault | 否 | 商业独有 |
| 运营治理 | 会话回溯/分叉重放、意图租约、技能提案、出厂重置、密钥自检、中心-边缘同步、对象存储、利用元数据、资产聚合 | 部分（审计/任务归档） | 否 | **商业独有** |

### 2.2 已下放社区的时间线（与本次相关）

| 下放批次 | 社区版本 | 商业内部版本 | 内容 |
|---|---|---|---|
| 执行器层身份治理 | **v0.4.128** | v0.10.12–15 | 命令改写 / curl 环境 / HTTP 头兜底 / 凭据剥离 |
| 扫描产出纪律 | **v0.4.127** | v0.10.16 教训 | 前台超时、sqlmap 口径、无命中核对、矩阵上限、成单纪律 |
| OPSEC P0 提示词层 | v0.4.126 | — | 工具 UA 统一、载荷卫生、CRS 913 对抗 |
| 升级弱网韧性 | v0.4.125 | #104 | 断点续传、镜像候选、重试退避 |

### 2.3 仍为商业独有（本次未下放）

执行沙箱（bubblewrap + 双车道 + 三档）、git PATH 垫片、图像/文档处理加固、OPSEC 三档治理中枢、
身份 Profile 全家桶/强制阻断/流量审计/证书去品牌、后渗透五域状态机、专家包、验证五件套、
支付专项、黑灰产专项、多出口故障转移、完整凭据保险库、运营治理九项。

### 2.4 文档口径校正

1. 商业版文档以 **v0.4.128 为社区基线**；截至本研判日，社区已到 v0.4.130。v0.4.129 合入的
   honeyguard 是“蜜罐反制检测 + 隔离 + git 消毒 + 容器加固”，**不是**商业版意义上的执行沙箱，
   但已经把 KAIYANG 沙箱计划里 P2 的大部分与 P0 的一部分做掉了（详见 §4.2）。
2. 文档把“SSH 跳板出口面”列为商业独有；KAIYANG 仓库已有 `egress/sshjump.go`（v0.7.1 自研），
   说明这一项在 KAIYANG 侧不是空白。
3. 文档把“已录流量身份审计”列为商业独有；KAIYANG 已有 `traffic/idscan*.go` + `kaiyang-maint idscan`
   离线只读扫描，但**没有**端点化、按任务时间窗、覆盖率报告的商业形态。两者不能等同。

---

## 3. 对 KAIYANG 的建议表

价值/成本/风险均为工程判断：成本按单人日估算，含接线与测试，不含运维磨合。

### 3.1 建议表

| 功能 | 价值 | 成本 | 风险 | 建议 |
|---|---|---|---|---|
| **go-mitmproxy v1.9.2 → v1.9.5**（127） | 高：修复代理拨号 panic 导致熔断失效 | 0.1d | 低：仅依赖升级，回归 traffic 包 | **立即** |
| **v0.4.127 扫描纪律**（前台超时/sqlmap 去 `--delay`/无命中核对/矩阵上限/成单纪律） | 高：直接提升扫描产出与结论可信度 | 0.5d | 中：提示词硬尾与 KAIYANG 自有文本合并，需防重复与冲突 | **立即** |
| **v0.4.128 opsec 包**（命令改写 + curl env + 头兜底 + 凭据剥离） | 高：执行器层兜底，模型忘带参数也不裸奔 | 1–1.5d | 中：命令改写误伤、UA 与其他通道不一致 | **立即** |
| **子进程凭据剥离单独先上**（`ScrubEnv`/`ScrubCredentials`） | 高：收掉第三方 PoC 顺手 `env` 外带 | 0.3d | 低：键表明确，有回滚开关 | **立即**（可作为 opsec 的第一刀） |
| **TLS 自签证书去品牌**（`tlsmgr/selfsigned.go` 的 `Organization: KAIYANG` / `CN: KAIYANG Local CA`） | 中：TLS 握手是稳定的平台指纹 | 0.2d | 低：改证书主体；已签发 CA 需重建或加新 CA | **立即**（自研，非上游） |
| **v0.4.129 honeyguard**（detect 9 规则 + quarantine + git 消毒 + guard 四层融合 + DB 规则 v8 + 提示词） | 极高：直接覆盖 ArtexPot 三类攻击，替代沙箱计划 P2 与 P0-6 大半 | 2–3d | 中：正则误伤合法渗透命令；需 audit/ask/block 三档渐进 | **立即**（最高优先） |
| **v0.4.129 docker-compose.hardened.yml**（非 root + cap_drop + read_only + no-new-privileges + 资源上限） | 高：关闭持久化与提权面，Docker 部署即刻生效 | 0.3d | 中：`read_only` 使一键更新/hostd 装工具失效；data 目录需 chown 10001 | **立即**（需配套开关与文档） |
| **v0.4.129 git 消毒**（GIT_CONFIG_NOSYSTEM / ext 协议禁 / hooksPath / fsmonitor / `--no-checkout` + archive） | 高：堵住 Class 1 可信工具失守 | 0.3d | 低：独立纯函数，易测 | **立即** |
| **v0.4.129 隔离目录约定**（`untrusted/` + 清执行位 + meta + 执行检测） | 高：给不可信工件一个明确边界 | 1d | 中：改变 artifact 落盘路径，需同步 http_request/download/解包与提示词 | **下一批**（与 honeyguard 同批更省） |
| **v0.4.129 egress-guard**（dnsmasq + ipset 域名白名单，monitor/enforce，任务范围同步） | 高：出站默认拒绝，防数据外传 | 3–5d（含运维） | 高：仅 Linux+Docker；CDN 共享 IP、OAST/gist 放行连带；代理在容器外时裁决不到目标域名 | **下一批**（生产 Linux 先评估，Windows 开发环境无法验证） |
| **v0.4.129 OAST**（HTTP token 铸造/回调/限速，任务绑定） | 中：盲 SSRF/XXE/无回显注入的回连证明 | 1–2d | 中：监听只绑 loopback，公网可达需操作员隧道；token 生命周期与清理 | **下一批** |
| **v0.4.128 原生 HTTP 浏览器头兜底** | 中：validators/payment 不再以 Go-http-client 指纹出站 | 0.3d | 低：显式头优先 | **下一批** |
| **v0.4.129 透明代理 tproxy**（SOCKS5 + iptables REDIRECT + SO_ORIGINAL_DST + DNS 转发） | 中：裸 TCP/DNS 强截进代理链 | 5d+ | 高：Linux only、网络栈侵入、与现有 mihomo/sshjump 重叠 | **不做**（现有出口链已够） |
| **v0.4.129 rea 三技能**（二进制/应用行为/漏洞验证逆向方法论） | 低–中：方法论补充 | 2d | 低：文档型技能，但需与现有逆向技能去重 | **不做/观察**（优先度低于沙箱） |
| **v0.4.130 安装链路修复** | 低：仅安装体验 | 0.2d | 低 | **不做**（与安全能力无关，按需 cherry-pick） |
| **商业版 OPSEC 三档治理中枢** | 高：行为层不被 WAF 聚类 | 5–8d 自研 | 高：无源码、档位语义复杂、易误伤扫描 | **不做**（见 §4.3，先做单一收敛档 + 薄令牌桶） |
| **商业版 bwrap 执行沙箱** | 极高：真正的执行隔离 | 5–10d 自研 | 高：bwrap 可用性、性能、运维；Windows 开发环境不可测 | **下一批**（按 KAIYANG 自有 P1 计划，不照抄商业版） |
| **密钥与 agent 分离**（jwt.key/vault.key 移出 `/app`，hostd root-only tmpfs） | 极高：RCE 后拿不到平台密钥 | 2–3d | 中：主服务读取路径改造、部署迁移 | **下一批**（沙箱计划 P0-3，必须自研） |
| **env 允许列表**（替代 `FilterSensitiveEnv` 黑名单） | 极高：canary 永不进入子进程 | 1–2d | 中：可能误伤工具所需变量，需白名单校准 | **立即**（沙箱计划 P0-1；上游 128 的黑名单不够） |
| 商业版后渗透五域/专家包/验证五件套/黑灰产/支付/运营治理 | — | 很高 | 很高 | **不做**（商业独有或超出产品范围） |

### 3.2 排序逻辑

按“利用后影响 × 成本”排序，而不是按上游发版顺序：

1. **先修已有真实缺陷**：mitmproxy 熔断失效、sqlmap `--delay` 拖慢 blind 取数。两项都已在
   KAIYANG 现有代码里可验证，不需要等沙箱改造。
2. **再上执行器层身份与凭据剥离**：v0.4.128 是完整包，但 `ScrubEnv` 可以独立先上，风险最低。
3. **然后上 honeyguard 三件套**：它把“目标内容 → 本机执行”的常见路径（curl|bash、pickle、
   目标 pip、git checkout）从“无检测”变成“检测 + 隔离 + 审计”，是沙箱之前性价比最高的一层。
4. **容器加固**：与 honeyguard 同批，形成“Go 层检测 + 容器层收权”的纵深。
5. **最后才是 egress-guard 与自研 bwrap 沙箱**：两者都重，且 egress-guard 有平台限制。

### 3.3 明确不做

- **商业版三档 OPSEC 治理中枢**：无源码，档位语义与预算悬崖需要长期实测收敛；KAIYANG 现阶段的
  提示词层 + 出口代理 + 单一限速档已能覆盖大部分 CRS 行为聚类风险。若确有需求，做“单档 + 令牌桶 +
  按任务预算”，不做三档状态机。
- **商业版 bwrap 沙箱照抄**：没有公开实现，且 KAIYANG 已有自己的 P1 设计（bwrap + namespace +
  seccomp + cgroup）。应当按自有设计推进，不等待上游。
- **后渗透五域状态机、专家包、验证五件套、黑灰产、支付、运营治理**：商业独有，且与 KAIYANG
  当前“授权渗透 + 证据交付”的产品边界不一致；引入会显著扩大攻击面与合规面。
- **透明代理 tproxy**：与现有 mihomo / proxyprobe / sshjump 的出口链重叠，收益不足以抵消
  网络栈侵入与 Linux-only 限制。
- **rea 技能线**：方法论价值存在，但优先级低于沙箱与 OPSEC；且 KAIYANG 已有逆向/移动技能，
  需先做去重评估。
- **身份 Profile 全家桶 / 强制阻断 / 流量审计商业化**：KAIYANG 已有离线 `idscan`，
  在沙箱与出站白名单落地前，做全家桶属于优化顺序错误。

---

## 4. 特别评估：沙箱 / 身份治理 / OPSEC 三档 / 出口韧性

### 4.1 KAIYANG 当前状态（核对自仓库）

- `docs/security/artexpot-countermeasure-plan.md`：状态 **“暂缓，未实施”**（2026-12-02），
  P0–P3 全部为待办；仓库未为此改任何代码。
- 容器：`Dockerfile` 已建 `kaiyang` UID/GID 10001，但 `docker-compose.yml` **没有**
  `read_only` / `cap_drop` / `no-new-privileges` / 资源上限；`/app` 对同 uid 可写。
- 密钥：`server/server.go` 的 `keyDir` 在可执行文件旁（Docker 内即 `/app`），agent 子进程同 uid 可读。
- 出网：有录制代理/代理池/`mihomo`/`sshjump`，但 agent 可 `curl --noproxy '*'` 直连。
- 环境变量：`agent/provider.go` 的 `FilterSensitiveEnv` 是黑名单；`ScrubSensitiveEnv` 只清固定列表。
- 身份：`agent/ops_tails.go` 有 v0.4.126 的工具 UA 提示词；`agent/tools_ua.go` 有统一 UA 常量；
  但**没有** v0.4.128 的执行器层命令改写/curl env/transport 兜底。
- 蜜罐防线：无 `honeyguard`、无 `untrusted/` 约定、无 git 消毒、无 honeypot 提示词尾巴。
- 内置拦截规则：seed 批次已到 **v7**（KAIYANG 自有 v6 痕迹清理、v7 原生 C2），与上游
  v0.4.129 的 honeyguard v7 **编号冲突**，移植必须用 v8。

### 4.2 沙箱计划逐项映射（避免重复造轮子）

| KAIYANG 计划项 | 上游覆盖 | 结论 | 说明 |
|---|---|---|---|
| P0-1 env 允许列表 | v0.4.128 `ScrubEnv`/`ScrubCredentials` 是**黑名单 + 后缀** | **移植 + 升级** | 128 能收掉显式凭据键，但收不掉 `ARTEX_CANARY` 之类未知键；allowlist 仍须自研 |
| P0-2 移除 canary | 无 | **自研保留** | honeyguard 不处理 `ARTEX_CANARY`；上游也没有评测隔离模式 |
| P0-3 密钥移出 `/app` | 无（商业版独有“凭据保险库”） | **自研保留** | 上游社区没有密钥分离实现 |
| P0-4 `/app` 只读切分 | **v0.4.129 `docker-compose.hardened.yml`** | **直接采用（Docker 路径）** | 非 root + cap_drop + read_only + tmpfs + 资源上限；裸机 systemd 仍需自研 |
| P0-5 出网默认拒绝 | **v0.4.129 egress-guard**（域名白名单 + 任务范围同步） | **评估采用** | 仅 Linux+Docker；非 Linux 退回“远端出口代理 + 审计” |
| P0-6 命令级硬闸 | **v0.4.129 honeyguard `Scan` 9 规则 + DB 规则批次** | **直接移植** | 覆盖 `curl` 管道进 shell、进程替换、base64 解码进 shell、下载→chmod→执行、pickle、目标 pip/npm、git checkout、/dev/tcp |
| P1 不可信 artifact 沙箱 | **无** | **自研保留** | 上游只有检测与隔离目录，没有 namespace/seccomp/cgroup 执行隔离 |
| P2 安全解析与 artifact 策略 | **v0.4.129 `quarantine` + `Scan`** | **直接移植，放弃自研 `artifact_policy.go`** | `untrusted/` 段名约定 + 清执行位 + 元数据 + 执行/安装检测；pickletools 静态分析工具可保留 |
| P3 进程/网络检测与诱捕 | 无 | **自研保留（可选）** | 上游没有 eBPF/Falco 类检测；honeyguard 只做命令静态检测 |

**结论：计划 10 项中，约 5 项可由 v0.4.129 直接或部分满足（P0-4、P0-5、P0-6、P2 大半），
P1 沙箱、P0-2/P0-3 密钥与 canary、P3 检测仍必须自研。** 因此正确的顺序不是“等沙箱做完再上其它”，
而是“先移植 129 的防线把暴露面压下来，再按自有 P1 做真正的执行隔离”。

### 4.3 OPSEC 三档治理

- 商业版三档（静默/均衡/强攻）是**行为层**治理：令牌桶、扫描器并发/时序参数、总预算/单主机预算，
  并且支持运行中切换。社区版 127/128 只有**提示词层 + 身份注入**，没有速率中枢。
- KAIYANG 不要追求三档对齐：
  1. 三档的档位语义（尤其“静默档”的预算悬崖）需要大量实战数据收敛，闭源无法复刻；
  2. KAIYANG 的任务模型是“授权、按任务 scope、可审计”，不需要商业版的交战档位；
  3. 现有 `guard` 已是所有工具调用的必经点，适合做**单档令牌桶 + 单主机预算**，成本约 1–2 天，
     比三档状态机低一个数量级。
- 建议：把“OPSEC 三档”降级为“**单一收敛档 + 可配置速率/预算**”，与 egress-guard 的 enforce
  模式配合；不引入档位切换 UI。

### 4.4 身份治理

分层看，避免把“基础层”误当“全家桶”：

| 层 | 上游/ KAIYANG 现状 | 建议 |
|---|---|---|
| 提示词层（工具显式带 UA） | KAIYANG 已有（v0.4.126 硬尾） | 保留 |
| 执行器命令改写 | 上游 v0.4.128；KAIYANG 无 | **移植** |
| curl/sqlmap 环境 | 上游 v0.4.128；KAIYANG 无 | **移植** |
| 原生 HTTP 头兜底 | 上游 v0.4.128；KAIYANG 无 | **移植** |
| 子进程凭据剥离 | 上游 v0.4.128；KAIYANG 黑名单 | **移植 + 升级 allowlist** |
| 浏览器 Profile 全家桶 | 商业独有 | **不做**（现有头集已够） |
| 登录态/流量身份审计 | 商业独有；KAIYANG 有离线 `idscan` | 保留离线工具，不建端点化 |
| TLS 证书去品牌 | 商业独有；KAIYANG 自签 CA 仍带 `KAIYANG` | **立即自研**（0.2d，见 §3.1） |
| 强制阻断出站品牌载体 | 商业独有 | **不做**（等 egress-guard 落地后再评估） |

关键判断：**v0.4.128 的价值在“执行器兜底”，不在“身份全家桶”。** 移植它不会把 KAIYANG 变成
商业版身份治理，也不要因此推迟更重要的凭据/沙箱工作。

### 4.5 出口韧性

商业版“出口韧性”包含多出口健康跟踪/故障转移、SSH 跳板、请求分流、错误分类、时序抖动；
社区版 127/128 不含这些。v0.4.129 的 egress-guard 与透明代理是**相邻但不同层**的能力：

| 维度 | egress-guard（129） | 透明代理（129） | 商业版出口韧性 |
|---|---|---|---|
| 回答的问题 | 能去哪（目的白名单） | 从哪出（强制进代理链） | 出口坏了怎么办（健康/切换） |
| 执行位置 | 宿主 DOCKER-USER 链 | 容器内 iptables/DNS | 平台调度层 |
| KAIYANG 现状 | 无 | 无（有 mihomo/sshjump） | 有 proxyprobe/mihomo 严格端口健康 |
| 建议 | 评估采用（Linux 生产） | 不做 | 做薄层：探活 + 失败切换 + 错误分类，不照抄 |

KAIYANG 已有 `proxyprobe` 与 `mihomo` 的端口健康检查，缺的是“多出口优先级 + 失败切换 +
任务级错误分类”。这是 1–2 天的薄层，不需要引入上游 tproxy。

### 4.6 最终分工（避免重复造轮子）

**直接移植（不要自研）**
- honeyguard `Scan` / `quarantine` / `git` 消毒
- docker-compose.hardened.yml
- opsec 命令改写 / curl env / transport 头 / 凭据剥离
- v0.4.127 扫描纪律文本与测试
- go-mitmproxy v1.9.5

**移植后改造（不要原样照搬）**
- egress-guard：Linux 生产采用；Windows/macOS 用远端出口代理 + 审计替代
- 隔离目录：路径约定可搬，但落盘点要接 KAIYANG 的 http_request/download/解包链路
- 命令硬闸：规则可搬，但 DB 批次必须用 **v8**（KAIYANG 已占 v7）

**必须自研（上游没有）**
- env 允许列表（比 128 黑名单更强的目标态）
- canary 移除与评测隔离
- 密钥与 agent 分离
- bwrap/namespace/seccomp/cgroup 执行沙箱（P1）
- 进程/网络检测与任务级告警（P3，可选）
- 多出口故障转移薄层

---

## 5. 移植与验收要点

### 5.1 依赖与兼容性核查

| 项 | 核查结果 | 处理 |
|---|---|---|
| Norma `hook.UpdatedInput` | KAIYANG `replace` 到 `chu0119/Norma v0.4.4`；该版本 `hook.Result` 已含 `UpdatedInput`，`harness/tools.go` 已消费 | **无需升级 Norma 即可移植 opsec 命令改写**；上游用 v0.4.5，升级与否单独评估 |
| go-mitmproxy | KAIYANG v1.9.2；上游 v1.9.5 | 直接升级并跑 `traffic` 包回归 |
| 拦截规则 seed 批次 | KAIYANG 已用 v1–v7（v6 痕迹清理、v7 原生 C2） | honeyguard 规则必须新增 **v8**，并按 AGENTS.md 要求配“按名补种 + enabled 工具集合并”，防止 flag 早退吞规则 |
| 提示词硬尾 | KAIYANG `agent/ops_tails.go` 与上游同结构（`scannerFirstGuidance` / `coverageMatrixPlannerGuidance` / `scopeVerifyPlannerGuidance` / `execFacePlannerGuidance`），但文本已分叉（146 行 vs 165 行） | 手工合并 127 的 3 段新增，避免整文件覆盖；合并后跑 `ops_tails_test.go` 等价断言 |
| 容器 read_only | 会破坏 selfupdate 与 hostd 运行期装工具 | 加固档显式关闭预装（`POJUN_PREINSTALL_TOOLS=0`），并在文档写明“改用镜像升级” |
| egress-guard | 仅 Linux + Docker；Windows/macOS Docker Desktop 不支持 `network_mode: host` + NET_ADMIN | 不做跨平台承诺；Windows 开发环境无法验收，需 Linux 测试机 |
| 数据目录权限 | hardened 档要求宿主 `data/` chown 10001 | 部署脚本/文档补齐，否则启动即失败 |

### 5.2 验收清单（建议）

- [ ] `go build ./...` 通过；`go test ./guard/ ./agent/ ./opsec/`（新增包）通过。
- [ ] 命令改写矩阵：12 例（which/grep/pkill/rm 不改写；sudo/env/timeout/nohup 包装识别；
      nmap 仅 -sC/-sV/--script；dalfox 仅请求子命令；显式 UA 原样；幂等）。
- [ ] 凭据剥离：显式键表与后缀键不外带；代理/CA/路径变量保留；两个回滚开关有效。
- [ ] honeyguard：curl|bash、pickle.load、目标 pip、git clone 四类命中；普通 `pip install requests`
      不命中；`pickletools` 静态分析不命中；隔离目录执行默认 block。
- [ ] 容器加固：非 root、cap 全丢、根只读、`/tmp` tmpfs、资源上限；一键更新按预期不可用。
- [ ] 出站白名单（若采用）：selftest 10 项 PASS；monitor 校准后再 enforce；任务范围同步幂等。
- [ ] 回归：现有扫描/利用/浏览器/内网/OOB 任务成功率不低于改造前基线。

### 5.3 回滚开关（沿用上游命名，便于对照）

| 开关 | 作用 |
|---|---|
| `POJUN_IDENTITY_INJECT=off` | 关闭命令改写，恢复原文 |
| `POJUN_CHILD_ENV_INHERIT_ALL=1` | 恢复子进程继承平台凭据 |
| `POJUN_HONEYPOT_GUARD=off` | 关闭蜜罐防线 |
| `POJUN_HONEYPOT_MODE=audit / block / ask` | 高危命令命中策略 |
| `POJUN_HONEYPOT_QUARANTINE_MODE=audit / ask` | 隔离目录执行策略（默认 block） |
| `EGRESS_MODE=monitor / enforce / off` | 出站白名单模式 |

KAIYANG 新变量应使用 `KAIYANG_*` 并提供 `POJUN_*` 回退（遵循 AGENTS.md §7）。

---

## 6. 风险与未决问题

1. **honeyguard 是正则检测，不是沙箱。** 它能覆盖常见形态，但可被编码/变量展开/多阶段绕过；
   不能替代 P1 执行隔离。对外表述必须避免“已防住 ArtexPot”。
2. **误伤风险。** `pickle.load`、`pip install ./`、`git clone` 在合法渗透中也会出现；默认应
   audit/ask，block 只用于“从隔离目录执行/安装”，与上游默认一致。
3. **隔离目录改变工作流。** artifact 落盘路径变化会影响 `http_request` 下载、解包、报告取证；
   需要同步改提示词与工具回执，否则模型会找不到文件。
4. **egress-guard 的白名单模型有固有边界。** CDN 共享 IP、OAST/gist 放行连带、代理在容器外时
   无法裁决目标域名；enforce 前必须 monitor 校准。
5. **加固档破坏运维便利。** read_only 与“一键更新/运行期装工具”冲突，需要在产品层明确取舍，
   不能默认全开。
6. **商业版文档是厂商材料。** 本文对商业版能力的描述均来自公开说明，未做独立验证；不应据此
   推断其实现细节或安全性。
7. **KAIYANG 与上游的提示词已分叉。** 直接 cherry-pick 文件会覆盖 KAIYANG 的自有硬尾；
   必须按段落合并并跑守门测试。

---

## 附录 A 引用

- GitHub compare：`https://github.com/chu0119/Pojun/compare/v0.4.126...v0.4.128`
- Releases：`https://github.com/chu0119/Pojun/releases/tag/v0.4.127`、`.../v0.4.128`、`.../v0.4.129`
- 本地源码：`_pojun128/Pojun-0.4.128`（v0.4.128 快照，无 `.git`）
- 关键文件（v0.4.128）：`opsec/opsec.go`、`guard/guard.go`、`agent/ops_tails.go`、
  `agent/tools_http.go`、`agent/tools_jobs.go`、`agent/worker.go`、`server/server.go`、`go.mod`
- 关键文件（v0.4.129，仅公开仓库）：`honeyguard/{honeyguard,detect,quarantine,git}.go`、
  `docker-compose.hardened.yml`、`docs/egress-guard-部署与运维.md`、`docs/蜜罐反制防护.md`
- 商业版公开说明：`pojun_commercial.txt`（v1.0，2026-12-03，商业版 v0.10.24 / 社区版 v0.4.128）
- KAIYANG 现状：`docs/security/artexpot-countermeasure-plan.md`、`agent/provider.go`、
  `agent/ops_tails.go`、`db/intercept_builtin_rules.go`、`tlsmgr/selfsigned.go`、`go.mod`

## 附录 B 明确不做清单

| 项 | 理由 |
|---|---|
| 商业版 OPSEC 三档治理中枢 | 无源码、档位语义需长期收敛；改做单档令牌桶 |
| 商业版 bwrap 沙箱照抄 | 无公开实现；按 KAIYANG 自有 P1 设计推进 |
| 后渗透五域状态机 | 商业独有，超出当前产品边界 |
| 专家包体系 | 商业独有，需要签名/市场/权限治理配套 |
| 验证五件套 | 商业独有；现有三类验证器 + OAST 已覆盖主要场景 |
| 黑灰产打击专项 | 商业独有，场景与合规边界不同 |
| 支付安全专项 | 商业独有 |
| 运营治理九项 | 商业独有，非当前阶段 |
| 透明代理 tproxy | 与现有 mihomo/sshjump 重叠，Linux-only |
| rea 三技能 | 优先级低，需先与现有逆向技能去重 |
| 身份 Profile 全家桶/强制阻断/流量审计端点化 | 现有离线 idscan + 头集已够；先做沙箱与出站 |
| v0.4.130 安装链路修复 | 与安全能力无关，按需 cherry-pick |
