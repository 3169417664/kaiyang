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

