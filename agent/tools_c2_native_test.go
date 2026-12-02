package agent

import (
	"context"
	"encoding/json"
	"strings"
	"testing"

	actool "github.com/Autumn-27/norma/tool"
)

// 原生 C2 / Payload Lab 的注册与绑定边界（不依赖 PG）：
//  1. 工具必须出现在 PlannerTools / WorkerTools / MainAgentTools 三张清单里
//     （AGENTS.md 的「实现了必须注册」教训）；
//  2. BuiltinToolSeeds 只把它们绑定到 mainagent——worker/planner 不应自主
//     开端口、生成载荷或审批植入体。
func TestNativeC2AndPayloadToolsRegisteredMainAgentOnly(t *testing.T) {
	ts := NewToolSet(nil, "")
	required := []string{
		"c2_listener_create", "c2_listener_start", "c2_listener_stop", "c2_payload",
		"c2_sessions", "c2_session_approve", "c2_task", "c2_tasks",
		"c2_task_approve", "c2_task_cancel", "c2_events",
		"payload_list", "payload_generate", "payload_scan",
	}
	lists := map[string][]actool.CoreTool{
		"planner":   ts.PlannerTools(),
		"worker":    ts.WorkerTools(),
		"mainagent": ts.MainAgentTools(),
	}
	for name, tools := range lists {
		got := map[string]bool{}
		for _, tool := range tools {
			got[tool.Name()] = true
		}
		for _, key := range required {
			if !got[key] {
				t.Errorf("%s 工具清单缺少 %s", name, key)
			}
		}
	}

	seeded := map[string][]string{}
	for _, s := range BuiltinToolSeeds() {
		seeded[s.Key] = s.Agents
	}
	for _, key := range required {
		agents, ok := seeded[key]
		if !ok {
			t.Errorf("%s 未被 BuiltinToolSeeds 播种", key)
			continue
		}
		if len(agents) != 1 || agents[0] != "mainagent" {
			t.Errorf("%s 默认绑定应为 [mainagent]，实际 %v", key, agents)
		}
	}
}

// 非管理员发起的运行（RunAdminFrom=false）必须被工具闸门拒绝，
// 与 /api/c2n/*、/api/payload-lab/* 的 admin-only 映射一致。
func TestNativeC2AndPayloadToolsRefuseNonAdmin(t *testing.T) {
	ts := NewToolSet(nil, "")
	ts.SetTaskID(1)
	ctx := WithRunAdmin(context.Background(), false)
	cases := []struct {
		tool actool.CoreTool
		want string
	}{
		{ts.c2Sessions(), "仅管理员"},
		{ts.payloadList(), "仅管理员"},
	}
	for _, tc := range cases {
		res, err := tc.tool.Call(ctx, json.RawMessage(`{}`), nil)
		if err != nil {
			t.Fatalf("%s: %v", tc.tool.Name(), err)
		}
		if !res.IsError || !strings.Contains(res.Flatten(), tc.want) {
			t.Errorf("%s 非管理员应被拒绝，得到 isErr=%v %q", tc.tool.Name(), res.IsError, res.Flatten())
		}
	}
}

// 管理员上下文但 store 未初始化 → 明确返回「未启用」，而不是空成功。
func TestNativeC2ToolsReportUnavailableWithoutStore(t *testing.T) {
	old := nativeC2
	nativeC2 = nil
	t.Cleanup(func() { nativeC2 = old })

	ts := NewToolSet(nil, "")
	ts.SetTaskID(1)
	res, err := ts.c2Sessions().Call(context.Background(), json.RawMessage(`{}`), nil)
	if err != nil {
		t.Fatal(err)
	}
	if !res.IsError || !strings.Contains(res.Flatten(), "未启用") {
		t.Fatalf("未初始化时应返回未启用，得到 isErr=%v %q", res.IsError, res.Flatten())
	}
}
