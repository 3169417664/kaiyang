package server

import (
	"net/http"
	"testing"
)

func TestPermissionForRequestMapsCoreRoutes(t *testing.T) {
	cases := []struct {
		method, path string
		want         string
		mapped       bool
	}{
		{http.MethodGet, "/api/tasks", "task:read", true},
		{http.MethodPost, "/api/tasks", "task:write", true},
		{http.MethodDelete, "/api/tasks/12", "task:delete", true},
		{http.MethodDelete, "/api/tasks/12/artifacts/34", "task:delete", true},
		{http.MethodGet, "/api/tasks/12/review/proposed", "review:read", true},
		{http.MethodPost, "/api/tasks/12/review/33/approve", "review:approve", true},
		{http.MethodGet, "/api/tasks/12/topology", "topology:read", true},
		{http.MethodPost, "/api/tasks/12/topology/nodes", "topology:write", true},
		{http.MethodGet, "/api/tasks/12/llm/resolution", "llm:read", true},
		{http.MethodGet, "/api/agents/planner/prompt/chain", "agent:read", true},
		{http.MethodGet, "/api/agents/work_x/llm-route", "agent:read", true},
		{http.MethodGet, "/api/tasks/12/program-profile", "task:read", true},
		{http.MethodPut, "/api/tasks/12/program-profile", "task:write", true},
		{http.MethodGet, "/api/tasks/12/credentials", "task:read", true},
		{http.MethodPost, "/api/tasks/12/credentials", "task:write", true},
		{http.MethodPut, "/api/tasks/12/credentials/3", "task:write", true},
		{http.MethodDelete, "/api/tasks/12/credentials/3", "task:delete", true},
		{http.MethodGet, "/api/rbac/me", "auth:self", true},
		{http.MethodGet, "/api/rbac/users", "rbac:read", true},
		{http.MethodGet, "/api/audit/logs", "log:read", true},
		{http.MethodGet, "/api/hostenv", "hostenv:read", true},
		{http.MethodGet, "/api/hostenv/fix", "hostenv:read", true},
		{http.MethodPost, "/api/hostenv/fix", "hostenv:write", true},
		{http.MethodPost, "/api/hostenv/install", "hostenv:write", true},
		{http.MethodPost, "/api/hostenv/install-batch", "hostenv:write", true},
		{http.MethodGet, "/api/llm/quotas", "llm:read", true},
		{http.MethodPost, "/api/llm/quotas/refresh", "llm:write", true},
		{http.MethodPost, "/api/llm/profiles/3/quota", "llm:write", true},
		{http.MethodPost, "/api/llm/profiles/3/quota/refresh", "llm:write", true},
		{http.MethodGet, "/api/listeners", "c2:read", true},
		// 原生 C2 / Payload Lab：显式映射到 c2（operator/viewer 未授予 = admin-only）。
		{http.MethodGet, "/api/c2n/listeners", "c2:read", true},
		{http.MethodPost, "/api/c2n/listeners", "c2:write", true},
		{http.MethodPost, "/api/c2n/sessions/3/approve", "c2:write", true},
		{http.MethodGet, "/api/payload-lab/templates", "c2:read", true},
		{http.MethodPost, "/api/payload-lab/build", "c2:write", true},
		{http.MethodGet, "/api/payload-lab/builds/9/download", "c2:read", true},
		{http.MethodGet, "/api/reports", "report:read", true},
		{http.MethodGet, "/api/knowledge/search", "knowledge:read", true},
		{http.MethodGet, "/api/credentials/intranet", "credential:read", true},
		{http.MethodGet, "/api/webshells", "webshell:read", true},
		{http.MethodGet, "/api/webshells/7", "webshell:read", true},
		{http.MethodPost, "/api/webshells", "webshell:write", true},
		{http.MethodPut, "/api/webshells/7", "webshell:write", true},
		{http.MethodPost, "/api/webshells/7/exec", "webshell:write", true},
		{http.MethodPost, "/api/webshells/7/probe", "webshell:write", true},
		{http.MethodPost, "/api/webshells/probe-all", "webshell:write", true},
		{http.MethodPost, "/api/webshells/7/register-asset", "webshell:write", true},
		{http.MethodGet, "/api/webshells/7/audit", "webshell:audit", true},
		{http.MethodDelete, "/api/webshells/7", "webshell:delete", true},
		{http.MethodGet, "/api/workspace/list", "workspace:read", true},
		{http.MethodPost, "/api/workspace/write", "workspace:write", true},
		{http.MethodGet, "/api/assets", "asset:read", true},
		{http.MethodGet, "/api/traffic", "traffic:read", true},
		{http.MethodGet, "/api/traffic/retention", "traffic:read", true},
		{http.MethodPost, "/api/traffic/retention", "traffic:delete", true},
		{http.MethodGet, "/api/cleanup/jobs", "config:read", true},
		{http.MethodPost, "/api/cleanup/jobs/7/retry", "config:write", true},
		{http.MethodGet, "/api/exploration/findings", "finding:read", true},
		{http.MethodGet, "/api/settings", "config:read", true},
		{http.MethodPost, "/api/update/apply", "config:write", true},
		{http.MethodGet, "/api/unknown-module", "", false},
	}
	for _, tc := range cases {
		got, mapped := permissionForRequest(tc.method, tc.path)
		if mapped != tc.mapped || got != tc.want {
			t.Errorf("%s %s -> (%q,%v), want (%q,%v)", tc.method, tc.path, got, mapped, tc.want, tc.mapped)
		}
	}
}

func TestUnmappedRouteIsDenyByDefault(t *testing.T) {
	if _, mapped := permissionForRequest(http.MethodGet, "/api/not-in-the-map"); mapped {
		t.Fatal("未映射路由必须返回 mapped=false，由 requireAuth 限制为 admin-only")
	}
}
