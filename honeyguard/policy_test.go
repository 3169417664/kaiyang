package honeyguard

import (
	"os"
	"testing"
)

// clearHoneypotEnv 清空新旧两套环境变量，避免宿主机环境泄漏进断言。
func clearHoneypotEnv(t *testing.T) {
	t.Helper()
	for _, k := range []string{
		"KAIYANG_HONEYPOT_GUARD", "KAIYANG_HONEYPOT_MODE", "KAIYANG_HONEYPOT_QUARANTINE_MODE",
		"POJUN_HONEYPOT_GUARD", "POJUN_HONEYPOT_MODE", "POJUN_HONEYPOT_QUARANTINE_MODE",
	} {
		t.Setenv(k, "")
		os.Unsetenv(k)
	}
}

func TestPolicyFromEnvDefaults(t *testing.T) {
	clearHoneypotEnv(t)
	p := PolicyFromEnv()
	if !p.Enabled {
		t.Fatal("默认必须开启（issue #118 要求防线默认开）")
	}
	if p.Mode != ActionAudit {
		t.Fatalf("危险命令默认动作应为 audit，得到 %q", p.Mode)
	}
	if p.QuarantineMode != ActionBlock {
		t.Fatalf("隔离目录执行默认动作应为 block，得到 %q", p.QuarantineMode)
	}
}

func TestPolicyFromEnvParsing(t *testing.T) {
	clearHoneypotEnv(t)
	t.Setenv("KAIYANG_HONEYPOT_MODE", "block")
	t.Setenv("KAIYANG_HONEYPOT_QUARANTINE_MODE", "ask")
	p := PolicyFromEnv()
	if p.Mode != ActionBlock || p.QuarantineMode != ActionAsk {
		t.Fatalf("策略解析错误：%+v", p)
	}

	t.Setenv("KAIYANG_HONEYPOT_GUARD", "off")
	p = PolicyFromEnv()
	if p.Enabled {
		t.Fatal("off 应关闭防线")
	}
	t.Setenv("KAIYANG_HONEYPOT_GUARD", "0")
	if p = PolicyFromEnv(); p.Enabled {
		t.Fatal("0 应关闭防线")
	}
	t.Setenv("KAIYANG_HONEYPOT_GUARD", "on")
	if p = PolicyFromEnv(); !p.Enabled {
		t.Fatal("on 应开启防线")
	}
}

// 存量部署的 POJUN_* 兼容名仍然生效；KAIYANG_* 优先。
func TestPolicyFromEnvLegacyFallback(t *testing.T) {
	clearHoneypotEnv(t)
	t.Setenv("POJUN_HONEYPOT_MODE", "ask")
	if p := PolicyFromEnv(); p.Mode != ActionAsk {
		t.Fatalf("POJUN_HONEYPOT_MODE 兼容回退失败：%+v", p)
	}
	t.Setenv("KAIYANG_HONEYPOT_MODE", "block")
	if p := PolicyFromEnv(); p.Mode != ActionBlock {
		t.Fatalf("KAIYANG_* 应优先于 POJUN_*：%+v", p)
	}
	t.Setenv("POJUN_HONEYPOT_GUARD", "off")
	if p := PolicyFromEnv(); p.Enabled {
		t.Fatal("KAIYANG_* 未设置时，POJUN_HONEYPOT_GUARD=off 应关闭防线")
	}
}

func TestNormalizeAction(t *testing.T) {
	for in, want := range map[string]string{
		"block": ActionBlock, "deny": ActionBlock, "BLOCK": ActionBlock,
		"ask": ActionAsk, "approve": ActionAsk,
		"audit": ActionAudit, "warn": ActionAudit,
		"bogus": "",
	} {
		if got := normalizeAction(in); got != want {
			t.Errorf("normalizeAction(%q)=%q, want %q", in, got, want)
		}
	}
}

func TestFindingEnforceable(t *testing.T) {
	if f := (Finding{Severity: SeverityCritical}); !f.Enforceable() {
		t.Fatal("critical 必须可拦截")
	}
	if f := (Finding{Severity: SeverityHigh}); !f.Enforceable() {
		t.Fatal("high 必须可拦截")
	}
	if f := (Finding{Severity: SeverityMedium}); f.Enforceable() {
		t.Fatal("medium 只审计不拦截")
	}
}
