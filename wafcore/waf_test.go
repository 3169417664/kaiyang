package wafcore

import "testing"

func TestDetectInterception_Cloudflare(t *testing.T) {
	h := map[string]string{"CF-Ray": "8a1b2c3d4e5f-SJC", "Server": "cloudflare"}
	got := DetectInterception(403, h, "<html>Access denied</html>")
	if got.Vendor != "cloudflare" {
		t.Fatalf("vendor = %q, want cloudflare", got.Vendor)
	}
	if !got.IsIntercepted() {
		t.Fatal("should be intercepted")
	}
	if len(got.Evidence) == 0 {
		t.Fatal("evidence must not be empty")
	}
}

func TestDetectInterception_ChallengeBody(t *testing.T) {
	got := DetectInterception(503, map[string]string{"cf-mitigated": "challenge"},
		"<html><title>Just a moment...</title></html>")
	if got.Kind != "cdn-challenge" {
		t.Fatalf("kind = %q, want cdn-challenge", got.Kind)
	}
	if !got.Retryable {
		t.Fatal("cdn challenge should be retryable")
	}
}

func TestDetectInterception_RateLimit(t *testing.T) {
	got := DetectInterception(429, nil, "Too many requests, slow down")
	if got.Kind != "rate-limit" {
		t.Fatalf("kind = %q, want rate-limit", got.Kind)
	}
}

func TestDetectInterception_IPBan(t *testing.T) {
	got := DetectInterception(0, nil, "")
	if got.Kind != "ip-ban" {
		t.Fatalf("kind = %q, want ip-ban", got.Kind)
	}
	if got.Retryable {
		t.Fatal("ip-ban must not be retryable")
	}
}

func TestDetectInterception_ModSecurity(t *testing.T) {
	got := DetectInterception(406, map[string]string{"Server": "Apache"},
		"Mod_Security: Not Acceptable!")
	if got.Vendor != "modsecurity" {
		t.Fatalf("vendor = %q, want modsecurity", got.Vendor)
	}
	if got.Kind != "block-page" {
		t.Fatalf("kind = %q, want block-page", got.Kind)
	}
}

func TestDetectInterception_Aliyun(t *testing.T) {
	got := DetectInterception(405, nil, `<html><body>acw_sc__v2</body></html>`)
	if got.Vendor != "aliyun" {
		t.Fatalf("vendor = %q, want aliyun", got.Vendor)
	}
}

func TestDetectInterception_None(t *testing.T) {
	got := DetectInterception(200, map[string]string{"Content-Type": "text/html"}, "<html>hello world</html>")
	if got.IsIntercepted() {
		t.Fatalf("should not be intercepted: %+v", got)
	}
	if got.Summary() != "未被拦截" {
		t.Fatalf("summary = %q", got.Summary())
	}
}

func TestBypassPlan_OrderedByCost(t *testing.T) {
	in := Interception{Kind: "block-page", Vendor: "modsecurity", Retryable: true}
	steps := BypassPlan(in)
	if len(steps) < 3 {
		t.Fatalf("want >=3 steps, got %d", len(steps))
	}
	for i := 1; i < len(steps); i++ {
		if steps[i].Cost < steps[i-1].Cost {
			t.Fatalf("steps not sorted by cost: %d(%d) before %d(%d)",
				i-1, steps[i-1].Cost, i, steps[i].Cost)
		}
	}
	for _, s := range steps {
		if s.Cmd == "" || s.Why == "" || s.Var == "" {
			t.Fatalf("step incomplete: %+v", s)
		}
	}
}

func TestBypassPlan_CloudflareHasTLS(t *testing.T) {
	steps := BypassPlan(Interception{Kind: "cdn-challenge", Vendor: "cloudflare", Retryable: true})
	found := false
	for _, s := range steps {
		if s.Var == "tls" {
			found = true
			break
		}
	}
	if !found {
		t.Fatal("cloudflare plan must include a TLS-fingerprint step")
	}
}

func TestBypassPlan_EmptyWhenClean(t *testing.T) {
	if steps := BypassPlan(Interception{Kind: "none"}); steps != nil {
		t.Fatalf("want nil for clean response, got %d steps", len(steps))
	}
}

func TestRenderBypassPlan_ContainsCmd(t *testing.T) {
	in := Interception{Kind: "ip-ban", Vendor: "", Confidence: "inferred", Retryable: false}
	out := RenderBypassPlan(in, BypassPlan(in))
	if out == "" {
		t.Fatal("render must not be empty")
	}
	if !contains(out, "curl") {
		t.Fatal("rendered plan should contain runnable curl commands")
	}
	if !contains(out, "ip-ban") {
		t.Fatal("rendered plan should name the interception kind")
	}
}

func TestRenderEscalation(t *testing.T) {
	out := RenderEscalation()
	for _, want := range []string{"换入口", "换协议", "换层", "换载体"} {
		if !contains(out, want) {
			t.Fatalf("escalation missing %q", want)
		}
	}
}

func TestWAFPromptNonEmpty(t *testing.T) {
	if len(Prompt()) < 100 {
		t.Fatal("waf prompt block too short")
	}
}

func contains(s, sub string) bool {
	return len(sub) == 0 || (len(s) >= len(sub) && indexOf(s, sub) >= 0)
}

func indexOf(s, sub string) int {
	for i := 0; i+len(sub) <= len(s); i++ {
		if s[i:i+len(sub)] == sub {
			return i
		}
	}
	return -1
}