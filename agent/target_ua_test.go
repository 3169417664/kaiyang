package agent

import (
	"os"
	"regexp"
	"strings"
	"testing"
)

// 平台默认 UA 必须只有一个来源（OPSEC：任务内所有通道 UA 一致，矛盾指纹比
// 工具指纹更醒目）。tools_http.go 的 http_request/session_login 已直接引用
// DefaultTargetUserAgent；poc_scaffold 生成的脚本则把 UA 写进 Python 字面量。
// 这里从源码回读两处，防止后人改常量时留下一份会漂移的副本。

var chromeUARe = regexp.MustCompile(`^Mozilla/5\.0 \(Windows NT 10\.0; Win64; x64\) AppleWebKit/537\.36 \(KHTML, like Gecko\) Chrome/\d+\.0\.0\.0 Safari/537\.36$`)

func TestDefaultTargetUserAgentIsChromeShape(t *testing.T) {
	if !chromeUARe.MatchString(DefaultTargetUserAgent) {
		t.Fatalf("默认 UA 不是合法 Chrome 形态: %q", DefaultTargetUserAgent)
	}
}

// TestDefaultTargetUserAgentSingleSource：tools_http.go 必须引用常量而不是再抄
// 一份字面量；session_login 走 doHTTP，因此同一赋值覆盖两个工具。
func TestDefaultTargetUserAgentSingleSource(t *testing.T) {
	src, err := os.ReadFile("tools_http.go")
	if err != nil {
		t.Fatalf("读 tools_http.go: %v", err)
	}
	if !strings.Contains(string(src), `req.Header.Set("User-Agent", DefaultTargetUserAgent)`) {
		t.Fatal("tools_http.go 的默认 UA 未引用 DefaultTargetUserAgent（出现漂移副本）")
	}
}

// TestPocScaffoldUsesPlatformUA：poc_scaffold 内嵌脚本的 UA 必须等于平台默认。
func TestPocScaffoldUsesPlatformUA(t *testing.T) {
	src, err := os.ReadFile("poc_scaffold.go")
	if err != nil {
		t.Fatalf("读 poc_scaffold.go: %v", err)
	}
	if !strings.Contains(string(src), DefaultTargetUserAgent) {
		t.Fatalf("poc_scaffold.go 的 UA 与平台默认不一致：期望包含 %q", DefaultTargetUserAgent)
	}
}
