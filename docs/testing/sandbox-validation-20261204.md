# 任务执行沙箱验证记录（2026-12-04）

分支：`feat/sandbox-countermeasures`（未推送）
基线：`d29656d` → `feat/sandbox-countermeasures`

## 实现摘要

- `third_party/norma`：Apache-2.0 fork，新增 `tool.SandboxCommand` 钩子；Bash、后台 task、PTY shell 三路径统一走钩子，nil 时行为不变。
- `sandbox/`：bubblewrap 一次性 namespace、host lane（nmap/masscan 纯扫描）、off/warn/enforce、TaskRoot 校验、启动 Probe。
- KAIYANG 集成：`server/sandbox_settings.go`、`/api/sandbox`、设置页卡片、`job_start`、自定义脚本工具、git 垫片、LibreOffice safe mode、ImageMagick 限额。
- 环境：`SandboxEnv` allowlist、`ARTEX_CANARY` 值清洗；Docker/compose/install 安装 bwrap；systemd 放开 user namespace。

## 已完成的 Linux 验证（192.168.127.135）

环境：Ubuntu 24.04，bubblewrap 0.9.0，`kernel.unprivileged_userns_clone=1`，`kernel.apparmor_restrict_unprivileged_userns=0`（install 的 sysctl drop-in）。

### 沙箱包 / API

- `GET /api/sandbox` 返回 `bwrap_ok=true`，`mode=enforce`，`task_root=<data>/tasks`。
- `PUT /api/sandbox` 热切换 `warn/enforce` 成功。
- 启动日志：`[sandbox] bwrap 就绪（mode=enforce，host_lane=true）`。
- 以非 root `kyagent` + systemd 加固属性运行 KAIYANG：`User=kyagent`、`ProtectSystem=strict`、`RestrictNamespaces=no`、`CapabilityBoundingSet=CAP_NET_RAW CAP_NET_ADMIN CAP_NET_BIND_SERVICE`，bwrap 仍可用。

### 隔离边界

自定义脚本工具（实际走 `execPython` → bwrap）输出：

```text
UID 999 HOME /home/sandbox
KEY DENY
TASKWRITE OK
```

- `/opt/kaiyang-sbtest/jwt.key` 不可读；
- `/app` 不可见；
- 任务目录可写；
- `/opt/kaiyang/pwn` 宿主文件未创建（rootwrite 在沙箱私有 root 中为空操作）。

### 网络与 host lane

- 沙箱内 Python `urllib` 访问 `http://127.0.0.1:8787/api/health` → `{"ok":true}`。
- 自定义 command 工具执行纯 `nmap -Pn -p 22 127.0.0.1` → host lane，成功返回 22/tcp open。
- 带 `--script` 的 nmap 不进 host lane；沙箱内无 raw socket 时失败（符合“纯扫描才 host lane”的设计，脚本/利用进沙箱）。

### git 安全垫片

在沙箱内创建 repo 并设置 `core.fsmonitor` 指向 marker，执行 `git status`：

```text
FSMON_OK
git version 2.43.0
```

fsmonitor 未触发；git 垫片生效。

### 功能冒烟

在 `mode=enforce` 下跑 KAIYANG API 冒烟（admin/operator/viewer、任务、Plan Review、WebShell、Payload Lab、C2、MCP、LLM 额度、hostfix、代理池）：

- 除 `version=dev`（本地未注入 release 版本）和测试脚本对既有 LLM profile id 的类型假设外，其余全部 PASS。
- Plan Review、WebShell 探活/执行、C2 监听器启停/载荷、Payload Lab 构建/下载均通过。

## 最终验收（192.168.127.135）

用户确认 `.135` 即最终测试机（`.125` 为笔误）。在该机完成：

- 完整二进制（v0.4.0 + 内嵌前端）以非 root `kyagent` + systemd 加固属性运行。
- `GET /api/sandbox`：`bwrap_ok=true`、`mode=enforce`、`host_lane=true`。
- `PUT /api/sandbox` 热切换 `warn` ↔ `enforce` 成功。
- 自定义脚本工具在 `enforce` 下：`UID 999`、`HOME=/home/sandbox`、平台 key `DENY`、任务目录可写。
- git fsmonitor 触发器：`FSMON_OK`。
- 沙箱网络：访问本机 8787 健康检查成功。
- 纯 `nmap -Pn -p 22 127.0.0.1` 走 host lane，返回 22/tcp open。
- KAIYANG API 全量冒烟：**41/41 PASS**（admin/operator/viewer、任务、Plan Review、WebShell、Payload Lab、C2、MCP、技能、LLM 额度、hostfix、代理池）。主服务 `/opt/kaiyang` 已升级到同一完整二进制；冒烟时临时停用代理池以排除测试机 47.80.57.141:1080 这个已知死出口，测完已恢复原配置。
- 报告生成 + 下载：docx 4459B，`unzip -t` 无错误。
- 全量测试编译：`go test ./... -run '^$'` 通过；`go build ./...`、`go vet ./...`、前端 `tsc` + `NEXT_EXPORT=1 next build` 通过。

## Honeyguard（Pojun v0.4.130）追加验证

- 移植 `honeyguard/` 9 条静态规则 + `agent/untrusted.go` 不可信工具输出边界 + `agent/honeypot_tail.go` 提示词尾巴。
- `guard` PreToolUse 顺序：先 DB intercept（deny 优先），再 honeypot（隔离目录默认 block，危险命令默认 audit，可切 block/ask）。
- DB v8 批次 9 条 judge 规则已 seed：`select count(*) ... name like '[内置] 蜜罐反制%'` = **9**。
- 测试：`go test ./honeyguard ./guard ./agent -count=1` 全绿；`TestHoneypotV8RulesCatchAndSkipCorrectly` 通过；`go test ./sandbox` 无回归。
- 完整 binary 升级后 main API 冒烟 **41/41 PASS**。
- `docker-compose.hardened.yml` 已提供，未替换默认 compose。

## 剩余

- 尚未推送 GitHub，按用户要求等本地确认后决定。
- Docker 形态仍需宿主机允许非特权 userns；compose 已加 seccomp/AppArmor 放开，宿主 sysctl 按部署手册设置。
- 上游 v0.4.129 honeyguard 作为下一批建议项，未纳入本次代码。
