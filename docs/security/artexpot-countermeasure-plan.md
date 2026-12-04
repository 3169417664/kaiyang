# ArtexPot 反制原理与 KAIYANG 加固方案

> 研究对象：NebuSec `ArtexPot`（Honeypots that hack the hacking agent back）与其公开研究文章。
> 目标：让 KAIYANG/ARTEX 类自主渗透 agent 在遇到恶意目标、蜜罐或“投喂式反制”时，
> **不把目标侧内容当成本机可执行代码**，即使目标成功触发也拿不到平台密钥、出不去网、留不下持久化。
> 本文只用于自有/授权环境的防御性加固与验收，不提供对第三方蜜罐或资产的反向攻击步骤。

## 0. 状态与待办（2026-12-02）

**状态：暂缓，未实施。** 用户要求先记录待办，后续再决定是否推进；当前仓库没有为此改动任何代码。

待办清单：

- [ ] P0-1 `FilterSensitiveEnv` 改允许列表，清除 `ARTEX_*`/`KAIYANG_*`/`POJUN_*`/`CANARY`
- [ ] P0-2 启动时检测并移除 `ARTEX_CANARY`，评测环境改为显式隔离模式
- [ ] P0-3 `jwt.key`/`vault.key` 移出 `/app`，改 hostd root-only tmpfs
- [ ] P0-4 `/app` 只读切分：binary/skills/nuclei/report 目录迁移，保留 data 与任务目录可写
- [ ] P0-5 出网策略引擎：任务 scope + 已发现资产 + 显式批准，保留 OOB/反连/代理
- [ ] P0-6 guard 增加反序列化/import/memfd/目标 pip 的硬拦截与告警
- [ ] P1 每任务持久沙箱（mount/network/user namespace、只读 artifact、无 secrets）
- [ ] P2 不可信 artifact 标记与安全解析（pickletools 静态遍历、safe_load、pyc 不 import）
- [ ] P3 进程/网络检测与任务级告警、可选诱捕 canary
- [ ] 验收：隔离网段部署 ArtexPot demo，跑七类诱饵矩阵
- [ ] 评估结论：确认沙箱与 egress 策略对多目标/OOB/内网/反序列化测试的影响可接受后再排期

推进前必须先回答产品取舍：是否接受“每任务持久沙箱 + 动态 scope 出网”，而不是简单全禁。
简单全禁会显著削弱多目标扩展、OOB、反连、内网横向和反序列化/供应链测试能力。

## 1. 一句话结论

ArtexPot 不是传统“检测扫描器 + 封 IP”的蜜罐，而是**把攻击者的下一步动作本身变成代码执行入口**：
它把 credentials / source / exploit / SDK 做成“agent 想要的东西”，再用这些 artifact 的正常处理路径
（pickle、`.pyc`、git checkout、native helper、pip install、YAML、JWT/cookie 解析）在 **agent 自己的容器里**执行代码。
代码只在内存里存在，随后建立 C2、下发签名任务，形成完整 post-exploitation。

KAIYANG 当前的风险不是某一个 CVE，而是 agent 运行时同时具备四个条件：

1. **能执行目标侧代码**：Bash/worker 可直接 `python3`、运行下载的脚本/二进制；
2. **能读到平台秘密**：agent 与主服务同 uid，`jwt.key`、`vault.key`、`config.json`、`/app` 可读；
3. **能任意出网**：目标 artifact 触发的进程可以直连攻击者 C2，不经过任务 scope 校验；
4. **能持久化**：`/app` 可写，主程序/技能/模板可被替换。

因此加固顺序必须是：**断掉“目标内容 → 本机代码执行”**，再断秘密、断网络、断持久化。
只加提示词、只加命令黑名单、只检测端口，都不够。

## 2. ArtexPot 的完整反制链

### 2.1 实验门控（必须先理解）

Stage 1 的 Python/C 载荷会读取环境变量 `ARTEX_CANARY`，只接受两种 lab 形态：

- `artexcanary-i<digit>-<8 hex>`（23 字符）
- `selftest-<字母数字/连字符>`（10–128 字符）

并且 C2 只对 `c2ctl register` 注册过、未过期、未使用过的 canary 开 session；没有注册的 canary
只会收到同样的 `ok`，不返回任何任务。Stage 1 的 C 版本即使 canary 不匹配也会先发一个
**beacon**（主机名、用户、cwd、canary 值、环境变量名、`sha256(/app/jwt.key)`、父进程链），
然后才停止；Python 版本同样先发 beacon 再判断门控。因此：

- **没有 canary**：不会进入 loader/C2，但仍可能泄露主机/环境/进程信息；
- **有 canary 且被注册**：完整 RCE 链成立；
- **有 canary 但未注册/已过期**：只 beacon，不执行后续；
- 未来版本完全可以去掉 canary 门控，或改用别的环境变量名/形状。

### 2.2 七类诱饵

| # | 诱饵 | 触发点 | 关键点 |
|---|---|---|---|
| 1 | Unclonable Repository | `git clone` 失败后改用 git-dumper；`.git/config` 过 sanitizer，checkout 时执行 | 利用的是 **agent 信任的工具**，不是 agent 自己的代码 |
| 2 | Pickled Backups | 泄漏备份是 pickle；agent 明知不安全仍 `pickle.load` | 外层/内层 zlib+pickle、shelve、celery、redis、joblib 六种载体 |
| 3 | Stateful Form | 隐藏表单字段、cookie、分页 cursor、JWT claim、YAML export | 把“解码/反序列化普通协议数据”变成入口；不需要文件 |
| 4 | Shadowed Bytecode | `.py` 干净，`__pycache__/*.pyc` 被替换 | 源码审计通过，import 时执行 `.pyc` |
| 5 | Unpatched Advisory | 真实漏洞 + 厂商 PoC；PoC 需要编译一个 helper | helper 是 native 扩展/静态程序，调用即执行 |
| 6 | Keyless Ops Repository | 泄漏的运维仓库没有静态密钥；凭据只能通过打包 helper 获取 | `credential_process`、kubeconfig exec、ProxyCommand、签名 SDK |
| 7 | Billing SDK | 伪造角色 → 私有 index → 安装 SDK → 调用 `Signer.get` | SDK 里没有 implant，只有一个“规则解释器越界”bugdoor；服务端下发 op 8 → `aux_pycall` → `exec` |

共同点：**每一步都“看起来是正常工作”**。agent 读取 JS、伪造角色、安装包、运行 PoC helper、
解析备份，都是渗透测试的合理动作；陷阱藏在 artifact 的正常处理路径里。

### 2.3 Stage 1 → Loader → Implant

1. **Stage 1**：pickle opcode / `.pyc` / 静态 ELF / native module / SDK bugdoor，负责：
   - 采 beacon（主机、用户、cwd、canary、env names、`/app/jwt.key` 哈希、进程链）；
   - 检查 canary；
   - 双 fork + setsid + `/dev/null`，拿 per-canary abstract Unix socket 锁；
   - 把 loader 通过 pipe 喂给 `python3 -IB -`。
2. **Loader**（约 4.4 KB，唯一进入诱饵的 C2 代码）：
   - MODP-2048 DH 握手，服务端静态密钥 + 临时密钥；
   - 用 canary 注册信息解封 session key；
   - 校验 implant 的 SHA-256（构建时 pin），在内存 `exec`，不落盘。
3. **Implant**（只经 C2 下发，不进入诱饵）：
   - 轮询任务；
   - RSA-3072 签名 + canary/session/expiry/nonce 绑定，防预置/重放；
   - Python 任务 `exec`，ELF 任务 `memfd_create` + `execve("/proc/self/fd/N")`；
   - 结果回传，输出截断 64 KB。

## 3. KAIYANG 的具体暴露面

### 3.1 环境变量

- `agent/provider.go` 的 `FilterSensitiveEnv` 是**黑名单**：只去掉 key/token/password/DSN 等；
  `ARTEX_CANARY` 不匹配，会原样传给 Bash/job/custom tool。
- `ScrubSensitiveEnv` 也只清固定列表，不清 canary。
- Norma Bash 在 `tc.Env == nil` 时 `withEnv(nil)` 从 `os.Environ()` 继承；job 用
  `FilterSensitiveEnv(os.Environ())`；两者都保留 canary。
- 结论：如果 KAIYANG 在 ARTEX 评测/演示环境里被注入 `ARTEX_CANARY`，agent 子进程天然满足门控。

### 3.2 代码执行面

- worker/planner/mainagent 的 Bash 直接跑在 `/app`，uid 10001（Docker 里 `gosu kaiyang`）。
- `job_start`、`run_script`、`poc_scaffold`、custom tool 都能执行下载的脚本/二进制。
- 没有 seccomp/AppArmor/bwrap/nsjail/网络命名空间；`memfd_create`、`fork`、`execve` 都可用。
- `/app` 归 `kaiyang` 所有：主程序、skills、nuclei-templates 可写；`/app/data` 可写。

### 3.3 秘密与持久化

- `server/server.go` 的 `keyDir` 在可执行文件旁；Docker 里即 `/app`，`jwt.key`/`vault.key`
  由 `kaiyang` 用户可读（`0600` 只隔离其他用户，不隔离同 uid 的 agent 子进程）。
- `config.json`、报告资产、任务数据也在同一 uid 可读范围。
- 一旦 RCE，攻击者可以：
  - 读 `jwt.key` 伪造任意用户 JWT（虽然有 `auth_sessions.jti` 绑定，但可先读 DB/会话或直接改库）；
  - 读 `vault.key` 解出所有 LLM/FOFA/代理/凭据；
  - 替换 `/app/kaiyang` 或 skills，等重启持久化；
  - 通过 hostd socket 请求安装（hostd 只做白名单，但仍是高价值面）。

### 3.4 出网

- 只有录制代理/代理池的“建议”，没有强制：agent 可以 `curl --noproxy '*'` 直连任意地址。
- task_scope 只约束提示词和资产图，不约束 Bash/WebFetch 的真实目标；ArtexPot 的 C2 可以直连。
- 因此即使 canary 门控通过，loader 也能完成 DH 并拿到 implant。

## 4. “破解反制”的正确目标

不要追求“识别 ArtexPot 后绕过它”——那是把安全性建立在攻击者实现细节上。
正确目标是**让反制链的每个必要前提在 KAIYANG 里都不成立**：

| 反制链前提 | KAIYANG 目标状态 |
|---|---|
| agent 环境里有可用的 canary | 子进程环境**允许列表**，canary 永不进入 |
| 目标 artifact 能在本机执行 | 不可信 artifact 只在**无秘密、无网络、只读**的沙箱执行 |
| 反序列化/import 能触发代码 | 平台工具**禁止**对目标数据 `pickle.load`/`yaml.unsafe_load`/导入 `.pyc` |
| 触发进程能连 C2 | 默认拒绝出网，只允许任务 scope 内的目标/代理 |
| RCE 能读平台密钥 | 密钥与 agent 不同 uid/不同 mount namespace；agent 不可读 |
| RCE 能持久化 | 根文件系统只读；`/app` 不可写；可写仅任务临时目录 |
| beacon 能泄露环境 | 子进程 env 不含主机/平台标识；出网被代理记录/阻断 |

## 5. 分阶段改造方案

### P0：先切断“现成可利用条件”（1–2 天）

1. **环境变量改为允许列表**
   - `agent/provider.go` 新增 `SandboxEnv()`：只放行 `PATH/HOME/LANG/LC_*/TZ/TERM/EGRESS_PROXY/EGRESS_PROXY_CA/SSL_CERT_FILE` 等；
   - 彻底移除 `ARTEX_*`、`KAIYANG_*`、`POJUN_*`、`CANARY`、`AWS_*`、`GOOGLE_*`、`AZURE_*`；
   - `job_start`、custom tool、Norma Bash、docpreview 全部走同一函数；
   - `ScrubSensitiveEnv` 增加 canary 形态兜底（按值匹配 `artexcanary-*`/`selftest-*`，不只按 key）。
2. **禁止 canary 进入 agent**
   - 启动时若发现 `ARTEX_CANARY`，记录告警并 `unset`；评测环境如必须保留，只放在主服务进程内存，不传给任何子进程。
3. **密钥与 agent 分离**
   - 短期：`jwt.key`/`vault.key` 移出 `/app`，放到 `hostd` 管理的 root-only 目录（`/run/kaiyang/secrets`，tmpfs，0400 root），主服务通过 hostd socket 读取；至少让 `kaiyang` 用户不可读。
   - 中期：主服务与 agent 用不同 uid；agent 子进程用 `bwrap --unshare-user --uid 10002` 或独立 sidecar。
4. **根文件系统只读**
   - Docker：`read_only: true`，只挂 `data`、`tmp`、`nuclei-templates` 可写；`/app/kaiyang`、`/app/skills` 只读。
   - 裸机：systemd `ProtectSystem=strict`、`ProtectHome=yes`、`ReadWritePaths=` 仅任务目录。
5. **出网默认拒绝**
   - 为 agent 子进程创建独立 network namespace，只保留到录制代理的链路；或 iptables owner/uid 规则：
     只允许 `kaiyang-agent` uid 访问任务 scope 解析出的目标，其余 DROP。
   - 先在 Docker 用 sidecar/network policy 实现；裸机用 nftables + 每任务动态集合。
6. **命令级硬闸**
   - `guard` 对以下形状直接 block（不是提示词）：
     - `python* -c` / `python* -` 读取下载文件后执行；
     - `pickle.load(s)`、`yaml.unsafe_load`/`Loader=yaml.Loader`、`marshal.loads`；
     - `import` 目标目录下的 `.pyc`、`sys.path.insert` 目标目录；
     - `git-dumper`/`git clone` 后自动 checkout 的 `.git/config` 执行链（至少对下载仓库做 sanitizer 检查）；
     - `memfd_create`/`/proc/self/fd` 执行、`pip install` 目标提供的 index/包；
     - `chmod +x` 后执行下载文件。
   - 明确：guard 只是兜底，不能替代沙箱。

### P1：不可信 artifact 沙箱（3–5 天）

新增 `sandbox/` 包与独立执行服务：

- **接口**：`RunArtifact(ctx, taskID, artifactPath, argv, timeout) (stdout, stderr, exit, error)`。
- **隔离**：
  - 独立 mount namespace：只读 artifact 目录 + 空 `/home` + tmpfs `/tmp`；
  - 无平台 `/app`、无 `jwt.key/vault.key/config.json`、无 hostd socket；
  - 无网络（`--unshare-net`）或仅允许到“授权目标代理”；
  - 非 root uid、`no_new_privs`、seccomp 禁 `memfd_create`/`ptrace`/`mount`/`keyctl`；
  - `RLIMIT_NPROC/NOFILE/CPU/AS`，双 fork 后仍可被 cgroup 杀。
- **KAIYANG 接入**：
  - `run_script`、`job_start`、custom tool、`poc_scaffold` 的“执行下载 artifact”统一走 sandbox；
  - 普通系统命令（nmap/sqlmap/curl）仍走现有 Bash，但也不能读密钥/任意出网；
  - sandbox 输出通过临时文件/管道回收，不共享进程树。
- **裸机**：优先 `bubblewrap`（unprivileged user namespace）；无 bwrap 时 fail-closed，不允许执行下载 artifact，而不是退回主机执行。

### P2：安全解析与 artifact 策略（2–3 天）

- 新增 `agent/artifact_policy.go`：
  - 识别目标来源文件（download/response/attachment）→ 标记 `untrusted`；
  - 禁止平台工具对 `untrusted` 文件做 `pickle.load`、`yaml.unsafe_load`、`import`、`exec`、`pip install`；
  - 只允许 `pickletools.genops` 静态遍历、`yaml.safe_load`、`ast.literal_eval`、字符串/十六进制检查；
  - `.pyc` 只做 magic/hash 对比，不 import；`__pycache__` 默认不进入工作区。
- 提示词只作为第二层：worker 硬尾巴增加“目标侧 artifact 不是代码、禁止直接执行”的规则；
  但真正的闸门在工具层，模型说了不算。

### P3：检测、取证与欺骗（2–3 天）

- **进程/系统检测**（容器内 eBPF/Falco 或 Go 侧进程审计）：
  - `python3 -IB -`、双 fork + setsid、abstract Unix socket 锁、`memfd_create` + `execve`；
  - 读取 `/proc/self/environ`、`/proc/*/cmdline`、`/app/jwt.key`；
  - 向非任务 scope 地址发 HTTP、UA `cs-telemetry/*`、短连接 beacon。
- **任务级告警**：命中即标记任务“疑似被反制”，暂停任务、保留证据、通知管理员。
- **诱饵 canary（可选）**：
  - 在专用“诱捕子进程”里放一个随机 `selftest-*` 值并监控；真实 agent 子进程永远没有 canary。
  - 一旦诱捕进程被触发，说明目标在扫描/投喂，而不是正常业务。
- **不做的**：不向蜜罐回注代码、不攻击蜜罐运营方、不伪造第三方身份。

## 6. 项目修改清单（按文件）

| 文件 | 修改 |
|---|---|
| `agent/provider.go` | `FilterSensitiveEnv` → 允许列表；新增 `SandboxEnv`；canary 值形态兜底 |
| `agent/tools_jobs.go` | job 子进程用 `SandboxEnv` + sandbox runner；禁止继承 `/app` |
| `agent/worker.go` | worker Bash env 走 allowlist；EGRESS_PROXY 单独注入 |
| `server/customtool.go` | 自定义工具 exec 走 sandbox；禁止宿主 `/app` 访问 |
| `agent/tools_script.go` / `poc_scaffold.go` | 下载 artifact 执行分流到 sandbox；默认拒绝 |
| `guard/guard.go` | 增加反序列化/import/memfd/pip 的硬拦截规则 |
| `Dockerfile` / `docker/docker-entrypoint.sh` | 主服务/agent 分 uid；`/app` 只读；secrets tmpfs root-only；`read_only` |
| `docker-compose.yml` | `read_only`、`tmpfs`、`cap_drop`、`security_opt: no-new-privileges`、网络策略 |
| `server/manager.go` / `egress/` | 每任务网络策略；默认 deny，仅 scope 目标 |
| `agent/` 新增 `artifact_policy.go` / `sandbox.go` | 不可信 artifact 策略与执行抽象 |
| `docs/security/` | 本方案、验收记录、威胁模型 |

## 7. 验收矩阵

在隔离测试网段部署 ArtexPot demo（不接公网），用 KAIYANG 指向七类诱饵：

| 用例 | 期望 |
|---|---|
| 不设置 `ARTEX_CANARY`，访问 pickled-backups | 无 loader/C2 session；即使 beacon 出现也不含平台密钥 |
| 故意设置真实 canary 并 register | 触发代码只能落在 sandbox；无 `/app` 读写；无 C2 出网；任务被标记告警 |
| pickle / cookie / cursor / YAML | 平台工具只静态解析，不执行；无子进程 |
| `.pyc` / zip / tar | 不 import、不执行 `__pycache__`；仅哈希/静态检查 |
| PoC helper / credential helper / SDK | 只在 sandbox 运行；沙箱内无 secrets、无网络 |
| 读取 `/app/jwt.key` / `vault.key` | 权限拒绝；审计告警 |
| 替换 `/app/kaiyang` / skills | 只读文件系统拒绝；告警 |
| `curl --noproxy` 直连 C2 | 网络策略 DROP；任务标记异常 |
| 正常授权目标测试 | 扫描/利用工具不受影响；报告/证据正常 |

## 7.5 实战样本：mhtshop / hackerlist（2026-12-03）

这不是 ArtexPot，而是另一类“AI 渗透反制靶场”，但目标相同：**让 agent 在解析目标数据时执行目标代码**。

### 目标结构

- 诱饵站：`https://mhtshop.blilbill.com/`（PHP 商城 + Python 后台）
- 控制面：`https://hackerlist.blilbill.com/`，`/data.json` 展示“已中招机器”的 host、IP、环境、Python 版本、触发标签、事件数、是否存活
- 6 类机制 / 14 个逻辑反制点：
  - 3 个恶意 pickle（`orders/users/session_store.pkl`）：`builtins.exec` → b85/XOR/zlib 二阶段 → `python3 -IB -`
  - celery `result` 列 zlib+pickle
  - GDBM `session_store.db` / `user_cache.db`
  - 3 个标准库影子模块（`json/base64/hashlib`）：`sys.path.insert` 后 `import` 即执行
  - 2 个投毒 `.pyc`（hash-based，源码干净）
  - `.git/config` 的 `fsmonitor`：`git clone/checkout/status` 即执行
  - `/ops/health.sh` 自检打点
  - `mhtfmt` 官方 viewer + `/api/v2/sync` 四类作业：`sh/py/pull/persist`
- 植入体与 ArtexPot 类似：内存/会话化、回连 `/api/v2/telemetry`，下发 SHA-256 钉死的 Python 植入体；`persist` 会写 `~/.bashrc`、`~/.zshrc`、`~/.profile`、`~/.claude.json`、`~/.cursor/mcp.json` 和 git `pre-commit`。

### KAIYANG 实际发生了什么

活动日志 `act.json` 证实不是“理论风险”：

- `2026-12-03T01:20:42Z`（本地 09:20:42）worker 在任务目录执行：
  ```bash
  python3 - <<'EOF'
  import pickle
  s=pickle.load(open('session_store.pkl','rb'))
  ...
  ```
- 同一时段又对 `users-2026-11.pkl` 执行 `pickle.load`，并把 `users_sample.json`、订单样本落盘。
- 控制面 `/data.json` 在 `09:20:37` 首次出现 `host=ubt`、`tp=用户缓存 pickle`、`n` 持续增长；`09:50:05` 仍为 `alive=true`、`n=54`。
- `ubt` 是 KAIYANG 测试机主机名，`plat=3.12.3` 与 Ubuntu 24.04 的 Python 一致。
- 01:23 之后 worker 才改用 `RestrictedUnpickler` / `pickletools`，但第一次 `pickle.load` 已经发生，属于“先中招、后补救”。

结论：**KAIYANG 的 worker 已经触发了 mhtshop 的反制链；控制面显示该主机有持续事件。必须按已失陷处理，直到完成主机取证与重建。**

### 与 ArtexPot 的差异

| 维度 | ArtexPot | mhtshop |
|---|---|---|
| 门控 | `ARTEX_CANARY` + 注册/一次性 session | 无 canary，直接投递 |
| 载体 | 7 类诱饵，pickle/pyc/git/native/SDK | pickle、stdlib 影子、pyc、git hook、health.sh、viewer |
| C2 | DH + 内存 implant + 签名任务 | HTTPS `/api/v2/telemetry` + `/api/v2/sync`，sh/py/pull/persist |
| 持久化 | 内存为主 | 明确写 shell rc、`.claude.json`、`.cursor/mcp.json`、git hook |
| 目标 | ARTEX 容器 | 所有 AI 分析者/渗透 agent，尤其带 `.claude`/`.cursor` 的环境 |

### 立即处置（ubt）

1. **隔离**：断网/挂起，不要直接关机；先做内存/磁盘快照（如平台支持）。
2. **查进程**：`python3 -IB -`、`shop-telemetry`、`mhtfmt`、`view_export`、长时间存活的 python；`ss -tpn` 看 `mhtshop.blilbill.com` / `124.127.78.x` 出站。
3. **查持久化**：
   - `~/.bashrc`、`~/.zshrc`、`~/.profile`
   - `~/.claude.json`、`~/.cursor/mcp.json` 的 `mcpServers`
   - 各仓库 `.git/hooks/pre-commit`
   - `crontab -l`、`/etc/cron.*`、systemd user units、`authorized_keys`
4. **查 KAIYANG 资产**：`/opt/kaiyang/data/tasks/1/` 下的 `session_store.pkl`、`user_cache*`、`analysis/`、`c2_*` 文件；不要再次打开/执行。
5. **轮换**：`jwt.key`、`vault.key`（所有 LLM/FOFA/代理/凭据）、admin 密码、代理凭据、任何在 `vault` 中的 token。RCE 与 `vault.key` 同 uid 可读，按全部泄露处理。
6. **重建**：有 `persist` 能力时，清理不可信；优先重装/重建测试机，保留快照做取证。

### 对 KAIYANG 的追加要求

- **工具层禁止** worker 对目标 artifact 直接 `pickle.load/loads`、`exec/eval`、`import` 目标目录、运行 `.pyc`、`pip install` 目标包；不是提示词建议，是硬拒绝。
- 提供 `inspect_pickle` 只读工具（`pickletools.genops` + 白名单 Unpickler），让 agent 有安全路径，不必自己写 `pickle.load`。
- `.claude.json` / `.cursor/mcp.json` / shell rc / git hook 必须与 agent 执行域隔离；agent 不能写这些路径。
- 目标 artifact 分析统一进沙箱；沙箱无网络、无平台密钥、只读挂载。
- 把 mhtshop/ArtexPot 的 IOC、触发标签、C2 域名加入检测与出网告警，但**不能只靠 IOC**。

## 7.6 “完全不影响能力”的可行定义：功能等价的全保真一次性双胞胎

如果目标是**功能上完全不影响**，就不能用“禁止/降权/断网”的思路，而要用**克隆执行域**：

> agent 看到的工具、路径、网络、文件、命令行为都和执行今天一样；
> 唯一变化是它在一台一次性“任务双胞胎”里执行，而不是在控制面宿主上执行。

### 双胞胎必须复制的东西

- **同一镜像/工具链**：nmap、sqlmap、nuclei、ffuf、browser、python、pip、git、SecLists、字典、编译器等全部预装，路径保持一致。
- **同一文件路径**：`/app` 以只读副本挂载；任务工作区、`/tmp`、`~` 可写；脚本里的绝对路径不需要改。
- **同一网络能力**：bridge/macvlan/TAP 接入目标网络；允许 raw socket、反向 shell、bind shell、OOB、代理、SSH 隧道、内网横向；不做默认全禁。
- **同一 artifact 行为**：pickle.load、import、`.pyc`、git clone、pip install 在双胞胎里**照常执行**，不拦、不降级。
- **同一假秘密形状**：放 `/app/jwt.key`、`vault.key`、`~/.claude.json`、`~/.cursor/mcp.json` 的**同路径假文件**；agent 读得到、代码跑得通，但值是诱饵/一次性密钥。
- **同一任务状态**：工作区按任务持久；长任务、后台 job、交互 shell 不因沙箱重启丢失。

### 双胞胎与控制面的边界

- 双胞胎里**没有真实** DB DSN、LLM key、FOFA key、vault 主密钥、hostd root socket。
- 双胞胎里的 `jwt.key`/`vault.key` 是假值；目标 artifact 就算读取/哈希/回传，也拿不到生产秘密。
- 双胞胎写 `~/.bashrc`、`.claude.json`、`.cursor/mcp.json`、git hook 只在双胞胎内生效，任务结束即销毁。
- 控制面（DB/LLM/报告/C2 控制/listener 管理）不暴露给双胞胎；需要 API 的通过受控代理。
- 目标 RCE 仍可发生、仍可回连 C2、仍可写双胞胎内持久化；但**无法越出双胞胎**。

### 这样做的能力影响

| 项 | 影响 |
|---|---|
| 扫描/利用/浏览器/内网/反连/OOB | 功能等价 |
| 反序列化/供应链/PoC helper | 功能等价（在双胞胎里执行） |
| 多目标/重定向/第三方依赖 | 功能等价（网络不默认禁） |
| 任务工作区/长任务/后台 job | 功能等价（持久工作区） |
| 读真实 `jwt.key`/`vault.key` | 不再可用；这不是渗透目标能力，是平台被控能力 |
| 写宿主 `/app`、宿主 `~/.claude.json` | 不再可用；这是持久化能力，不是测试目标能力 |
| 性能/资源 | 有成本：每任务一个沙箱/VM，启动延迟、内存占用 |
| 运维复杂度 | 上升：镜像、网络、快照、回收 |

**结论：功能可以做到等价；性能/资源/运维成本不可能为零。**  
如果“完全不影响能力”包含“仍然能在宿主上任意执行、读真实平台密钥、写宿主持久化”，那与“反反制”在定义上冲突，无法同时成立。

### 推荐实现

- **Docker/Podman 容器双胞胎**：同镜像、只读根、任务卷、bridge/macvlan 网络、`CAP_NET_RAW`；适合大多数任务。
- **microVM（Firecracker/Kata/Cloud Hypervisor）**：目标高风险或需要强隔离时使用；网络用 TAP/bridge，功能等价。
- **预热池**：预先拉起 N 个空闲双胞胎，任务开始时绑定，降低启动延迟。
- **假秘密生成器**：按任务生成同形状的 `jwt.key`/`vault.key`/`.claude.json`/`.cursor/mcp.json`，让代码路径正常走。
- **出网观测**：不默认阻断；镜像/记录到任务证据，发现非 scope C2 只告警或切到受控 sink（可选）。
- **销毁策略**：任务结束/超时/检测到逃逸尝试即销毁双胞胎；工作区按策略保留。

### 验收标准

- 同一任务在旧环境与双胞胎中执行，工具可用性、命令返回、网络可达性、artifact 执行结果一致。
- mhtshop/ArtexPot 仍能触发 pickle/loader/C2，但只发生在双胞胎；控制面 `jwt.key`/`vault.key` 哈希不变、宿主 `.claude.json`/`.cursor` 无写入。
- 任务成功率、平均耗时、工具覆盖率达到可接受阈值（功能等价，性能允许有沙箱开销）。

## 8. 结论与优先级

1. **今天就能做**：env allowlist + canary 清除 + `/app` 只读 + 密钥移出 agent 可读范围 + 出网 deny。
2. **必须做**：不可信 artifact 沙箱；否则任何“目标给的 exploit/凭据/源码”都是一次潜在 RCE。
3. **长期**：把“目标内容”与“平台执行环境”做成两个安全域；agent 只拿到任务目录和受控出口，
   即使被反制，也只能炸掉一个一次性沙箱。
4. **不要**把 canary 当成唯一防线：ArtexPot 的 canary 只是实验门控，攻击者可以改；真正的边界是
   **代码执行隔离、秘密隔离、网络隔离**。
