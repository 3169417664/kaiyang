package guard

import (
	"strings"
	"testing"
)

// 命中 Cloudflare 拦截页：要判出 block-page/cloudflare，并给出可执行矩阵。
// （403 按状态码归 block-page；厂商由 cf-ray/server 指纹判出。）
func TestAnalyzeShellOutputCloudflare(t *testing.T) {
	out := "HTTP/1.1 403 Forbidden\n" +
		"cf-ray: 8f3a2b1c9d\n" +
		"server: cloudflare\n\n" +
		"<html><title>Just a moment...</title>checking your browser</html>"
	in, plan := AnalyzeShellOutput(out)
	if !in.IsIntercepted() {
		t.Fatalf("应判为拦截，实际 kind=%q vendor=%q", in.Kind, in.Vendor)
	}
	if in.Kind != "block-page" || in.Vendor != "cloudflare" {
		t.Fatalf("判定不对: kind=%q vendor=%q", in.Kind, in.Vendor)
	}
	if len(in.Evidence) == 0 {
		t.Fatal("判定必须带证据")
	}
	if !strings.Contains(plan, "改 ") || !strings.Contains(plan, "curl") {
		t.Fatalf("矩阵应包含可执行命令与「改 X」标注，实际:\n%s", plan)
	}
}

// cf-mitigated 头是 Cloudflare 挑战的明确信号，应升级为 cdn-challenge，
// 且矩阵第一条给 TLS 指纹（curl_cffi）而不是普通 UA 伪装。
func TestAnalyzeShellOutputCFMitigated(t *testing.T) {
	out := "HTTP/1.1 200 OK\ncf-mitigated: challenge\n\n<html>checking</html>"
	in, plan := AnalyzeShellOutput(out)
	if in.Kind != "cdn-challenge" {
		t.Fatalf("应判 cdn-challenge，实际 %q", in.Kind)
	}
	if !strings.Contains(plan, "curl_cffi") {
		t.Fatalf("挑战页矩阵应给 TLS 指纹方案，实际:\n%s", plan)
	}
}

// 正常 200 页面不能被误判成拦截（回归：正文里出现 "content-type:" 字样曾导致误报）。
func TestAnalyzeShellOutputNormal(t *testing.T) {
	out := "HTTP/1.1 200 OK\n" +
		"content-type: text/html\n\n" +
		"<html><body>welcome content-type: text/html</body></html>"
	in, plan := AnalyzeShellOutput(out)
	if in.IsIntercepted() || plan != "" {
		t.Fatalf("200 正常页被误判: kind=%q vendor=%q plan=%q", in.Kind, in.Vendor, plan)
	}
}

// 无状态行（curl 报错）时整段当 body：不得 panic，命中拦截必须给置信度。
func TestAnalyzeShellOutputNoStatusLine(t *testing.T) {
	out := "curl: (52) Empty reply from server\nnote: forbidden"
	in, _ := AnalyzeShellOutput(out)
	if in.IsIntercepted() && in.Confidence == "" {
		t.Fatal("命中拦截必须给置信度")
	}
}
