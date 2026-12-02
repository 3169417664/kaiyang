package db

import "testing"

func TestRBACRolePermissionSetsAreValid(t *testing.T) {
	for _, list := range [][]string{operatorPermissions, viewerPermissions} {
		for _, key := range list {
			if _, ok := RBACPermissions[key]; !ok {
				t.Fatalf("角色权限 %q 不在权限目录中", key)
			}
		}
	}
}

func TestOperatorCannotManagePlatform(t *testing.T) {
	set := map[string]bool{}
	for _, k := range operatorPermissions {
		set[k] = true
	}
	for _, forbidden := range []string{
		"rbac:write", "rbac:read",
		"config:write", "config:read",
		"llm:write", "llm:read",
		"agent:write", "agent:read",
		"mcp:write", "mcp:read",
		"tool:write",
		"c2:read", "c2:write",
		"hostenv:read", "hostenv:write",
	} {
		if set[forbidden] {
			t.Fatalf("operator 不应拥有 %q", forbidden)
		}
	}
}

// WebShell 台账权限边界：读下放 viewer；执行/登记/编辑/探活给 operator；
// 执行审计只给 admin/operator；删除仅 admin。
func TestWebshellPermissionBoundaries(t *testing.T) {
	has := func(list []string, key string) bool {
		for _, k := range list {
			if k == key {
				return true
			}
		}
		return false
	}
	for _, key := range []string{"webshell:read", "webshell:write", "webshell:audit"} {
		if !has(operatorPermissions, key) {
			t.Fatalf("operator 应拥有 %q", key)
		}
	}
	if has(operatorPermissions, "webshell:delete") {
		t.Fatal("operator 不应拥有 webshell:delete（删除仅 admin）")
	}
	if !has(viewerPermissions, "webshell:read") {
		t.Fatal("viewer 应拥有 webshell:read")
	}
	for _, key := range []string{"webshell:write", "webshell:audit", "webshell:delete"} {
		if has(viewerPermissions, key) {
			t.Fatalf("viewer 不应拥有 %q", key)
		}
	}
}

func TestViewerIsReadOnlyAndCannotSeeAuditOrCredentials(t *testing.T) {
	set := map[string]bool{}
	for _, k := range viewerPermissions {
		set[k] = true
	}
	for key := range RBACPermissions {
		if len(key) > 5 && key[len(key)-5:] == ":write" && set[key] {
			t.Fatalf("viewer 不应拥有写权限 %q", key)
		}
	}
	for _, forbidden := range []string{"log:read", "credential:read", "rbac:read", "config:read", "llm:read", "agent:read", "mcp:read", "c2:read", "hostenv:read"} {
		if set[forbidden] {
			t.Fatalf("viewer 不应拥有 %q", forbidden)
		}
	}
}
