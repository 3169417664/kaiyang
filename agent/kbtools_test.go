package agent

import (
	"context"
	"encoding/json"
	"strings"
	"testing"

	actool "github.com/Autumn-27/norma/tool"
)

func callKB(t *testing.T, tool actool.CoreTool, args map[string]any) string {
	t.Helper()
	in, _ := json.Marshal(args)
	res, err := tool.Call(context.Background(), in, nil)
	if err != nil {
		t.Fatalf("call %s: %v", tool.Name(), err)
	}
	return res.Flatten()
}

// 武器库能按产品名检索到条目，返回结构里带 code/name/path。
func TestKBWeaponSearch(t *testing.T) {
	ts := NewToolSet(nil, "worker")
	out := callKB(t, ts.kbWeaponTool(), map[string]any{"query": "weblogic", "limit": 3})
	if !strings.Contains(out, "entries") || strings.Contains(out, `"total":0`) {
		t.Fatalf("weblogic 应命中武器库，实际: %s", clipTest(out, 300))
	}
	if !strings.Contains(out, "code") || !strings.Contains(out, "path") {
		t.Fatalf("返回缺少 code/path 字段: %s", clipTest(out, 300))
	}
}

// 空结果必须带 hint（模型「查一次空就放弃」是最常见失败模式）。
func TestKBWeaponEmptyHasHint(t *testing.T) {
	ts := NewToolSet(nil, "worker")
	out := callKB(t, ts.kbWeaponTool(), map[string]any{"query": "qqzzxxvvyyww", "limit": 3})
	if !strings.Contains(out, "hint") {
		t.Fatalf("空结果必须带 hint，实际: %s", clipTest(out, 300))
	}
}

// 三参数全空时必须明确报错，而不是静默返回空列表。
func TestKBWeaponRequiresArg(t *testing.T) {
	ts := NewToolSet(nil, "worker")
	out := callKB(t, ts.kbWeaponTool(), map[string]any{})
	if !strings.Contains(out, "至少给一个参数") {
		t.Fatalf("空参数应给明确提示，实际: %s", clipTest(out, 200))
	}
}

// nuclei / msf / payload 三个工具至少能返回结构正确的 JSON（空也算通过）。
func TestKBToolsRespondJSON(t *testing.T) {
	ts := NewToolSet(nil, "worker")
	cases := []struct {
		name string
		tool actool.CoreTool
		args map[string]any
	}{
		{"kb_nuclei", ts.kbNucleiTool(), map[string]any{"tag": "spring", "limit": 2}},
		{"kb_msf", ts.kbMSFTool(), map[string]any{"query": "smb", "limit": 2}},
		{"kb_payload", ts.kbPayloadTool(), map[string]any{"query": "command injection", "limit": 2}},
	}
	for _, c := range cases {
		out := callKB(t, c.tool, c.args)
		if !json.Valid([]byte(out)) {
			t.Fatalf("%s 返回不是合法 JSON: %s", c.name, clipTest(out, 200))
		}
	}
}

// 提示词块必须包含库规模与「查不到换同义词」纪律。
func TestKBPromptContent(t *testing.T) {
	p := KBPrompt()
	for _, want := range []string{"内置武器库", "kb_weapon", "同义词", "线索不是结论"} {
		if !strings.Contains(p, want) {
			t.Fatalf("KBPrompt 缺少 %q", want)
		}
	}
}

func clipTest(s string, n int) string {
	if len(s) <= n {
		return s
	}
	return s[:n] + "…"
}
