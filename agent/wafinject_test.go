package agent

import (
	"context"
	"encoding/json"
	"strings"
	"testing"

	actool "github.com/Autumn-27/norma/tool"
)

// fakeShell 造一个名字为 Bash 的工具，返回固定输出，用来验证包装层。
func fakeShell(name, output string) actool.CoreTool {
	return actool.Build(actool.Spec{
		Name:        name,
		Description: "fake",
		Run: func(context.Context, json.RawMessage, *actool.ToolContext) (actool.Result, error) {
			return actool.Text(output), nil
		},
	})
}

func callWrapped(t *testing.T, tool actool.CoreTool, cmd string) actool.Result {
	t.Helper()
	in, _ := json.Marshal(map[string]any{"command": cmd})
	res, err := tool.Call(context.Background(), in, nil)
	if err != nil {
		t.Fatalf("call: %v", err)
	}
	return res
}

// 命中拦截：Extra 里必须带「判定 + 矩阵」，且不含在 tool_result 正文里。
func TestWAFInterceptionInjectsExtra(t *testing.T) {
	resetWAFCounters()
	out := "HTTP/1.1 403 Forbidden\ncf-ray: abc123\nserver: cloudflare\n\nJust a moment..."
	wrapped := WithWAFInterception([]actool.CoreTool{fakeShell("Bash", out)})
	res := callWrapped(t, wrapped[0], "curl -s https://target/")
	if len(res.Extra) == 0 {
		t.Fatal("命中拦截必须注入 Extra 消息")
	}
	text := res.Flatten()
	for _, want := range []string{"拦截回灌", "判定", "累计被拦"} {
		if !strings.Contains(text, want) && !containsExtra(res, want) {
			t.Fatalf("Extra 缺少 %q；正文=%q", want, text)
		}
	}
	if strings.Contains(text, "拦截回灌") {
		t.Fatal("矩阵不应塞进 tool_result 正文（会污染结果解析）")
	}
}

// 同一条命令连续被拦 ≥3 次：第三条起必须给换层路径，不再给同一套矩阵。
func TestWAFInterceptionEscalatesAtThird(t *testing.T) {
	resetWAFCounters()
	out := "HTTP/1.1 403 Forbidden\nserver: cloudflare\n\nJust a moment..."
	wrapped := WithWAFInterception([]actool.CoreTool{fakeShell("Bash", out)})
	cmd := "curl -s https://target/login"
	var last actool.Result
	for i := 0; i < 3; i++ {
		last = callWrapped(t, wrapped[0], cmd)
	}
	if !containsExtra(last, "硬封") {
		t.Fatalf("第三次应判硬封并给换层路径，实际 Extra:\n%s", extraText(last))
	}
}

// 正常输出不注入任何东西（零开销路径）。
func TestWAFInterceptionSkipsNormal(t *testing.T) {
	resetWAFCounters()
	wrapped := WithWAFInterception([]actool.CoreTool{fakeShell("Bash", "HTTP/1.1 200 OK\n\nhello")})
	res := callWrapped(t, wrapped[0], "curl -s https://target/")
	if len(res.Extra) != 0 {
		t.Fatalf("正常响应不应注入 Extra，实际 %d 条", len(res.Extra))
	}
}

// 非 shell 工具原样透传（同一个对象，不额外包一层）。
func TestWAFInterceptionPassesThroughNonShell(t *testing.T) {
	tool := fakeShell("http_probe", "anything")
	got := WithWAFInterception([]actool.CoreTool{tool})
	if got[0] != tool {
		t.Fatal("非 shell 工具不应被包装")
	}
}

func extraText(res actool.Result) string {
	var b strings.Builder
	for _, m := range res.Extra {
		for _, c := range m.Content {
			b.WriteString(c.Text)
		}
	}
	return b.String()
}

func containsExtra(res actool.Result, want string) bool {
	return strings.Contains(extraText(res), want)
}

// resetWAFCounters 清掉包级计数，避免用例之间互相影响。
func resetWAFCounters() {
	wafBlockedCount = map[string]int{}
	wafBlockedOrder = nil
}
