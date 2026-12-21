package harness

import (
	"context"
	"encoding/json"
	"iter"
	"strings"
	"testing"

	"github.com/Autumn-27/norma/llm"
	"github.com/Autumn-27/norma/permission"
	"github.com/Autumn-27/norma/tool"
)

func TestMCPInstructionsSurviveSettlementFiltering(t *testing.T) {
	makeTool := func(name string) tool.CoreTool {
		return tool.Build(tool.Spec{
			Name: name, Description: "probe", Prompt: tool.MCPServerPrompt("example", "SETTLEMENT_GUIDANCE"), Schema: map[string]any{"type": "object"},
			Run: func(context.Context, json.RawMessage, *tool.ToolContext) (tool.Result, error) {
				return tool.Text("ok"), nil
			},
		})
	}
	a, b := "mcp__example__a", "mcp__example__b"
	in := QueryInput{Tools: tool.NewRegistry(makeTool(a), makeTool(b)), Messages: []llm.Message{llm.UserText("probe")}, PermissionMode: permission.ModeBypass, MaxTurns: 1, WorkingDir: t.TempDir(), Settlement: &Settlement{Prompt: "finish", DisabledTools: []string{a}}}
	calls := 0
	call := func(_ context.Context, req llm.CompletionRequest) iter.Seq2[llm.StreamEvent, error] {
		calls++
		count := 0
		for _, s := range req.Tools {
			count += strings.Count(s.Description, "SETTLEMENT_GUIDANCE")
			if calls == 2 && s.Name == a {
				t.Fatal("disabled tool still exposed")
			}
		}
		if count != 1 {
			t.Fatalf("request %d lost or duplicated instructions: %+v", calls, req.Tools)
		}
		events := textTurn("done")
		if calls == 1 {
			events = toolTurn("probe1", a, `{}`)
		}
		return func(yield func(llm.StreamEvent, error) bool) {
			for _, e := range events {
				if !yield(e, nil) {
					return
				}
			}
		}
	}
	term := drain(t, in, QueryDeps{CallModel: call})
	if calls != 2 || term.Reason != ReasonMaxTurns {
		t.Fatalf("calls=%d reason=%s", calls, term.Reason)
	}
}
