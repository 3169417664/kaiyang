package guard

import (
	"context"
	"encoding/json"
	"testing"

	"github.com/Autumn-27/norma/hook"
)

// 抓取类工具的 URL 必须折成伪命令进入统一检查：否则「Bash 里 curl 被规则
// 拦截，改走 WebFetch 就绕过」。
func TestWebFetchURLBecomesPseudoCommand(t *testing.T) {
	g := New()
	input, _ := json.Marshal(map[string]string{
		"url": "https://internal.example.com/admin", "prompt": "读取",
	})
	g.Hooks().PreToolUse(context.Background(), "WebFetch", input)
	entries := g.Audit()
	if len(entries) == 0 {
		t.Fatal("WebFetch 调用应写入审计")
	}
	last := entries[len(entries)-1]
	if last.Command != "curl https://internal.example.com/admin" {
		t.Fatalf("审计命令 = %q，期望折成 curl <url>", last.Command)
	}
}

func TestWithPseudoCommandPreservesFields(t *testing.T) {
	in := json.RawMessage(`{"url":"https://a.example/x","prompt":"p"}`)
	out := withPseudoCommand(in, "curl https://a.example/x")
	var m map[string]string
	if err := json.Unmarshal(out, &m); err != nil {
		t.Fatalf("输出不是合法 JSON: %v", err)
	}
	if m["url"] != "https://a.example/x" || m["prompt"] != "p" {
		t.Fatalf("原始字段丢失: %#v", m)
	}
	if m["command"] != "curl https://a.example/x" {
		t.Fatalf("伪命令未写入: %#v", m)
	}

	// 已有 command 字段时不覆盖（Bash 等真实命令面）。
	in2 := json.RawMessage(`{"command":"ls"}`)
	if got := string(withPseudoCommand(in2, "curl https://x")); got != string(in2) {
		t.Fatalf("已有 command 不应被覆盖: %s", got)
	}
}

// fetch 小写工具名同样纳入。
func TestLowercaseFetchURL(t *testing.T) {
	g := New()
	input, _ := json.Marshal(map[string]string{"url": "https://b.example/y"})
	g.Hooks().PreToolUse(context.Background(), "fetch", input)
	entries := g.Audit()
	if len(entries) == 0 || entries[len(entries)-1].Command != "curl https://b.example/y" {
		t.Fatalf("fetch 的 URL 未折成伪命令: %#v", entries)
	}
}

var _ = hook.PreToolUse
