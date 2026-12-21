package server

import (
	"net/http"
	"strings"

	"github.com/3169417664/kaiyang/db"
)

// RBAC 路由 → 权限映射。
//
// 与 AntiFox 的关键差异：**未映射路由默认 admin-only**，而不是放行。
// 新增路由必须在这里补映射，并补测试；否则 operator/viewer 会被 403。

func isAdmin(r *http.Request) bool { return accessIsAdmin(CurrentAccess(r)) }

func hostExecToolKind(kind string) bool {
	switch kind {
	case "command", "script", "shell":
		return true
	}
	return false
}

func crudPerm(method, module string) string {
	switch method {
	case http.MethodGet, http.MethodHead:
		return module + ":read"
	case http.MethodDelete:
		if _, ok := db.RBACPermissions[module+":delete"]; ok {
			return module + ":delete"
		}
		return module + ":write"
	default:
		return module + ":write"
	}
}

// permissionForRequest 返回 (权限键, 是否已映射)。mapped=false 表示未映射，
// requireAuth 会把它限制为 admin-only。
func permissionForRequest(method, fullPath string) (string, bool) {
	p := strings.TrimPrefix(fullPath, "/api")
	if p == "" {
		p = "/"
	}

	// 任务总览审计卡（GET /api/audit）与 /api/audit/logs 同口径：读权限即可。
	if p == "/audit" {
		return "log:read", true
	}
	// 运维维护/管理面路由显式映射（语义与未映射默认 admin-only 一致，避免依赖兜底）。
	if p == "/gc" {
		return "config:write", true
	}
	if strings.HasPrefix(p, "/admin/hardening") {
		if method == http.MethodGet || method == http.MethodHead {
			return "config:read", true
		}
		return "config:write", true
	}
	if strings.HasPrefix(p, "/mfa/") || p == "/mfa" {
		if method == http.MethodGet || method == http.MethodHead {
			return "config:read", true
		}
		return "config:write", true
	}

	// 顶部状态栏 / 出口状态横幅：登录后所有角色都可见（dashboard 读权限）。
	if p == "/system/statusbar" {
		return "dashboard:read", true
	}
	if p == "/egress/status" {
		return "dashboard:read", true
	}

	// 身份与审计
	switch {
	case p == "/rbac/me":
		return "auth:self", true
	case strings.HasPrefix(p, "/rbac"):
		if method == http.MethodGet || method == http.MethodHead {
			return "rbac:read", true
		}
		return "rbac:write", true
	case p == "/audit/logs":
		return "log:read", true
	case strings.HasPrefix(p, "/logs"):
		return "log:read", true
	}

	// 审核：读与审批分离
	if strings.Contains(p, "/review") {
		if method == http.MethodGet || method == http.MethodHead {
			return "review:read", true
		}
		return "review:approve", true
	}

	// 拓扑
	if strings.Contains(p, "/topology") {
		if method == http.MethodGet || method == http.MethodHead {
			return "topology:read", true
		}
		return "topology:write", true
	}

	// 任务级 LLM 配置属于 LLM 管理，不随 task:write 下放
	if strings.HasPrefix(p, "/tasks/") && strings.Contains(p, "/llm") {
		return crudPerm(method, "llm"), true
	}
	// 侧栏态势（S2）：只读计数，归仪表盘读权限（operator/viewer 均可）。
	if p == "/sidebar-status" {
		return "dashboard:read", true
	}
	// 规划纠偏（S2）：读快照跟随 task:read，创建/发送纠偏会话跟随 task:write。
	if strings.HasPrefix(p, "/tasks/") && strings.HasSuffix(p, "/plan-review") {
		if method == http.MethodGet || method == http.MethodHead {
			return "task:read", true
		}
		return "task:write", true
	}
	// 批量建任务（S2）：创建任务，operator+（task:write）。
	if p == "/tasks/batch" {
		return "task:write", true
	}
	// 未授权网段审批（ARTEX 0.4.8 期 4）：列表跟随 task:read；decide /
	// approve-all 是写操作，operator+（task:write）。顶层 /pending-scope 未映射
	// 会落到默认 admin-only，所以必须显式列出。
	// 待审意图汇总只读，跟随任务读权限（与 /tasks 一致）。
	// 内置武器库状态只读，跟随知识库读权限。
	if p == "/kb" {
		return "knowledge:read", true
	}
	if p == "/review/pending" {
		return "task:read", true
	}
	if strings.HasPrefix(p, "/pending-scope") {
		return crudPerm(method, "task"), true
	}
	// 超时任务重启（issue #110）：显式一等操作，operator+（task:write）。
	if strings.HasPrefix(p, "/tasks/") && strings.HasSuffix(p, "/restart") {
		return "task:write", true
	}
	// 任务级多角色凭据池 / SRC 众测 profile：跟随 task 读写权限。
	// 凭据秘密只在 DB 与 agent 解析层使用，接口只回 DTO（无 secret 字段）。
	if strings.HasPrefix(p, "/tasks/") && (strings.Contains(p, "/credentials") || strings.Contains(p, "/program-profile")) {
		return crudPerm(method, "task"), true
	}
	// 任务级拦截规则是安全控制面的一部分：读可下放，写仅 admin。
	if strings.Contains(p, "/intercept-rules") {
		if method == http.MethodGet || method == http.MethodHead {
			return "intercept:read", true
		}
		return "intercept:write", true
	}
	// ScopeSentry 数据源写入 = 配置一个会被服务端连接的 MCP URL，等价于 mcp:write；
	// 不能借用 asset:write 让 operator 绕过 admin-only 的 MCP 管理。
	if p == "/sync/scopesentry/datasource" {
		return "mcp:write", true
	}

	// 高危能力：admin-only 模块
	switch {
	// 原生 C2 / Payload Lab：显式映射到 c2 权限（operator/viewer 均未授予，
	// 因此等价 admin-only）。必须放在 /c2 前缀之前，否则 /c2n 会被 /c2 规则
	// 吞掉——语义上虽然同为 c2 模块，但显式映射让默认拒绝可被测试断言。
	case strings.HasPrefix(p, "/c2n"), strings.HasPrefix(p, "/payload-lab"):
		return crudPerm(method, "c2"), true
	case strings.HasPrefix(p, "/update"):
		return crudPerm(method, "config"), true
	case strings.HasPrefix(p, "/hostenv"), p == "/tools/inventory":
		return crudPerm(method, "hostenv"), true
	case strings.HasPrefix(p, "/listeners"), strings.HasPrefix(p, "/c2"):
		return crudPerm(method, "c2"), true
	case strings.HasPrefix(p, "/reverse"):
		// 反弹 shell handler 等价 C2 能力（拉起受管进程 + 接收目标回连）。
		return crudPerm(method, "c2"), true
	case strings.HasPrefix(p, "/vps"):
		// VPS 台账含 SSH 私钥/口令：读写都按 config 权限（默认 admin）。
		return crudPerm(method, "config"), true
	case strings.HasPrefix(p, "/recon-keys"):
		// 资产测绘 API key 是计费凭据，读写都按 config 权限（默认 admin）。
		return crudPerm(method, "config"), true
	case strings.HasPrefix(p, "/settings"), strings.HasPrefix(p, "/resource"),
		strings.HasPrefix(p, "/tls"):
		// 资源计划与 TLS/证书都属于管理面：读写都归 config 权限（默认 admin）。
		return crudPerm(method, "config"), true
	case strings.HasPrefix(p, "/cleanup"):
		// 删除后清理队列是运维控制面：读列表可给 config:read，重试/消费仅 admin。
		return crudPerm(method, "config"), true
	case strings.HasPrefix(p, "/llm/quotas"):
		// 额度读取可给 llm:read；刷新（POST）是管理动作，固定 llm:write。
		if method == http.MethodGet || method == http.MethodHead {
			return "llm:read", true
		}
		return "llm:write", true
	case strings.HasPrefix(p, "/llm/profiles/") && strings.Contains(p, "/quota"):
		// 保存额度设置 / 立即刷新都是 admin-only（llm:* 不在 operator/viewer 集合）。
		return crudPerm(method, "llm"), true
	case strings.HasPrefix(p, "/llm"):
		return crudPerm(method, "llm"), true
	case strings.HasPrefix(p, "/agents"), strings.HasPrefix(p, "/triggers"),
		strings.HasPrefix(p, "/visibility"), strings.HasPrefix(p, "/prompt-vars"):
		return crudPerm(method, "agent"), true
	case strings.HasPrefix(p, "/mcp"):
		return crudPerm(method, "mcp"), true
	case strings.HasPrefix(p, "/tools"):
		return crudPerm(method, "tool"), true
	}

	// 业务模块
	switch {
	case p == "/system-resources":
		// 仪表盘资源只读，viewer 也可见（不含凭据，只暴露用量百分比）。
		return "dashboard:read", true
	case p == "/stats" || strings.HasPrefix(p, "/tokens"), p == "/version":
		return "dashboard:read", true
	case strings.HasPrefix(p, "/workspace"):
		if method == http.MethodGet || method == http.MethodHead {
			return "workspace:read", true
		}
		return "workspace:write", true
	case strings.HasPrefix(p, "/exploration/findings"), strings.HasPrefix(p, "/findings"):
		return crudPerm(method, "finding"), true
	case strings.HasPrefix(p, "/planner-templates"), strings.HasPrefix(p, "/worker-templates"):
		return crudPerm(method, "task"), true
	case strings.HasPrefix(p, "/exploration"), strings.HasPrefix(p, "/tasks"),
		strings.HasPrefix(p, "/task-categories"), strings.HasPrefix(p, "/task-templates"),
		strings.HasPrefix(p, "/task-archives"), strings.HasPrefix(p, "/active"),
		strings.HasPrefix(p, "/chat"), strings.HasPrefix(p, "/conversations"),
		strings.HasPrefix(p, "/sessions"), strings.HasPrefix(p, "/tunnels"),
		strings.HasPrefix(p, "/side-questions"),
		strings.HasPrefix(p, "/commands"), strings.HasPrefix(p, "/llm-records"):
		return crudPerm(method, "task"), true
	case p == "/traffic/retention":
		// 留存执行等价于删除：POST 即使 dry_run 也属于删除控制面，不能给 viewer。
		if method == http.MethodGet || method == http.MethodHead {
			return "traffic:read", true
		}
		return "traffic:delete", true
	case strings.HasPrefix(p, "/traffic"):
		// 读与删必须分开：viewer 只有 traffic:read，不能清空证据。
		if method == http.MethodDelete {
			return "traffic:delete", true
		}
		return "traffic:read", true
	case strings.HasPrefix(p, "/webshells"):
		// WebShell 台账：列表/详情只读（operator+viewer）；登记/编辑/执行/探活/
		// 资产关联 operator+；执行审计 admin/operator；删除沿用高危规则仅 admin。
		// 执行接口会真实向目标发命令，因此不能借用只读权限。
		if (method == http.MethodGet || method == http.MethodHead) && strings.HasSuffix(p, "/audit") {
			return "webshell:audit", true
		}
		switch method {
		case http.MethodGet, http.MethodHead:
			return "webshell:read", true
		case http.MethodDelete:
			return "webshell:delete", true
		default:
			return "webshell:write", true
		}
	case strings.HasPrefix(p, "/credentials"):
		return "credential:read", true
	case strings.HasPrefix(p, "/assets"), strings.HasPrefix(p, "/companies"), strings.HasPrefix(p, "/sync"):
		return crudPerm(method, "asset"), true
	case strings.HasPrefix(p, "/intercept"), strings.HasPrefix(p, "/asset-intercept"):
		if method == http.MethodGet || method == http.MethodHead {
			return "intercept:read", true
		}
		// 审批待办可交给 operator；改规则 / 工具门控 / judge 配置仅 admin。
		if strings.HasPrefix(p, "/intercept/pending/") && strings.HasSuffix(p, "/decide") {
			return "intercept:approve", true
		}
		return "intercept:write", true
	case strings.HasPrefix(p, "/report-templates"), strings.HasPrefix(p, "/report-assets"):
		// Phase 5：模板 CRUD 与 Logo 上传/回放归入报告权限；未映射路由默认
		// admin-only，所以这里必须显式列出。
		return crudPerm(method, "report"), true
	case strings.HasPrefix(p, "/report"), strings.HasPrefix(p, "/reports"):
		return crudPerm(method, "report"), true
	case strings.HasPrefix(p, "/knowledge"):
		if p == "/knowledge/search" || p == "/knowledge/categories" || p == "/knowledge/logs" {
			return "knowledge:read", true
		}
		return crudPerm(method, "knowledge"), true
	case strings.HasPrefix(p, "/notify"):
		return crudPerm(method, "notify"), true
	case strings.HasPrefix(p, "/diagnostics"), strings.HasPrefix(p, "/egress"),
		strings.HasPrefix(p, "/proxypool/mihomo"):
		// 内核安装、SSH 跳板凭据、诊断包都属于管理面，不随 proxy:write 下放。
		return crudPerm(method, "config"), true
	case strings.HasPrefix(p, "/proxypool"):
		return crudPerm(method, "proxy"), true
	case strings.HasPrefix(p, "/vulnintel"):
		return crudPerm(method, "vulnintel"), true
	case strings.HasPrefix(p, "/skills"):
		return crudPerm(method, "skill"), true
	}

	return "", false
}
