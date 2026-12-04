package agent

import (
	"strings"
	"testing"
)

// 敏感环境过滤（子进程凭据隔离）：产品命名空间前缀与常见凭据片段都必须命中。
// 这里把口径钉成回归，防止后人加新变量时又把凭据漏回 Bash/MCP/脚本子进程。
func TestSensitiveEnvKey(t *testing.T) {
	sensitive := []string{
		"KAIYANG_PG_DSN", "ARTEX_PG_DSN", "ZCODE_PG_DSN",
		"KAIYANG_FOFA_KEY", "ARTEX_FOFA_KEY", "ZCODE_FOFA_KEY",
		"KAIYANG_LLM_PROVIDER", "ARTEX_LLM_BASE_URL", "ZCODE_INTERNAL_ENDPOINT",
		"KAIYANG_ANYTHING", "ARTEX_ANYTHING", "ZCODE_ANYTHING",
		"SERVICE_DSN", "SERVICE_URI", "DB_CONN", "CALLBACK_AUTH", "LOGIN_SESSION",
		"SOME_KEY", "OPENAI_API_KEY", "GITHUB_TOKEN", "APP_SECRET",
		"AWS_SECRET_ACCESS_KEY", "TLS_PRIVATE_KEY", "PGPASSWORD",
	}
	for _, k := range sensitive {
		if !sensitiveEnvKey(k) {
			t.Errorf("sensitiveEnvKey(%q) = false，应视为敏感", k)
		}
	}
	notSensitive := []string{
		"", "PATH", "HOME", "KAIYANG_UPDATE_PUBKEY",
		"KAIYANG_NO_FORCE_PASSWORD_CHANGE", "KAIYANG_HOSTD_ALLOW_UNVERIFIED",
		"LANG", "TZ",
	}
	for _, k := range notSensitive {
		if sensitiveEnvKey(k) {
			t.Errorf("sensitiveEnvKey(%q) = true，不应视为敏感", k)
		}
	}
}

func TestFilterSensitiveEnvDropsProductNamespaces(t *testing.T) {
	env := []string{
		"PATH=/usr/bin",
		"KAIYANG_PG_DSN=postgres://secret",
		"ARTEX_FOFA_KEY=abc",
		"ZCODE_TOKEN=xyz",
		"KAIYANG_UPDATE_PUBKEY=cHVibGlj",
		"LANG=C.UTF-8",
	}
	got := FilterSensitiveEnv(env)
	joined := strings.Join(got, "\n")
	for _, banned := range []string{"KAIYANG_PG_DSN", "ARTEX_FOFA_KEY", "ZCODE_TOKEN"} {
		if strings.Contains(joined, banned) {
			t.Errorf("FilterSensitiveEnv 泄露 %s: %v", banned, got)
		}
	}
	for _, want := range []string{"PATH=", "KAIYANG_UPDATE_PUBKEY=", "LANG="} {
		if !strings.Contains(joined, want) {
			t.Errorf("FilterSensitiveEnv 误删 %s: %v", want, got)
		}
	}
}

func TestFilterSensitiveEnvDropsCanaryValues(t *testing.T) {
	env := []string{
		"PATH=/usr/bin",
		"ARTEX_CANARY=artexcanary-i1-deadbeef",
		"SOME_LABEL=selftest-demo-1",
		"NORMAL=value",
	}
	got := FilterSensitiveEnv(env)
	joined := strings.Join(got, "\n")
	if strings.Contains(joined, "artexcanary") || strings.Contains(joined, "selftest-") {
		t.Fatalf("canary 值泄露到子进程环境: %v", got)
	}
	if !strings.Contains(joined, "NORMAL=value") {
		t.Fatalf("普通变量被误删: %v", got)
	}
}

func TestSandboxEnvIsAllowlist(t *testing.T) {
	env := []string{
		"PATH=/usr/bin",
		"HOME=/root",
		"EGRESS_PROXY=http://127.0.0.1:8788",
		"LANG=C.UTF-8",
		"LC_ALL=C.UTF-8",
		"LD_PRELOAD=/tmp/evil.so",
		"PYTHONPATH=/tmp/evil",
		"NODE_OPTIONS=--require /tmp/evil.js",
		"BASH_ENV=/tmp/evil.sh",
		"ARTEX_CANARY=artexcanary-i1-deadbeef",
		"OPENAI_API_KEY=sk-test",
	}
	got := SandboxEnv(env)
	joined := strings.Join(got, "\n")
	for _, banned := range []string{"LD_PRELOAD", "PYTHONPATH", "NODE_OPTIONS", "BASH_ENV", "ARTEX_CANARY", "OPENAI_API_KEY"} {
		if strings.Contains(joined, banned) {
			t.Errorf("SandboxEnv 放行了危险变量 %s: %v", banned, got)
		}
	}
	for _, want := range []string{"PATH=", "HOME=", "EGRESS_PROXY=", "LANG=", "LC_ALL="} {
		if !strings.Contains(joined, want) {
			t.Errorf("SandboxEnv 误删 %s: %v", want, got)
		}
	}
}
