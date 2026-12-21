package mcp

import (
	"bufio"
	"context"
	"encoding/json"
	"io"
	"iter"
	"strings"
	"testing"

	"github.com/Autumn-27/norma/harness"
	"github.com/Autumn-27/norma/llm"
	"github.com/Autumn-27/norma/permission"
	"github.com/Autumn-27/norma/tool"
)

func TestMCPInstructionsReachModelRequests(t *testing.T) {
	for _, deferred := range []bool{false, true} {
		t.Run(map[bool]string{false: "direct", true: "deferred"}[deferred], func(t *testing.T) {
			cr, sw := io.Pipe()
			sr, cw := io.Pipe()
			for _, p := range []io.Closer{cr, sw, sr, cw} {
				t.Cleanup(func() { p.Close() })
			}
			go func() {
				scan := bufio.NewScanner(sr)
				enc := json.NewEncoder(sw)
				for scan.Scan() {
					var req rpcRequest
					if json.Unmarshal(scan.Bytes(), &req) != nil || req.ID == 0 {
						continue
					}
					var result any
					switch req.Method {
					case "initialize":
						result = map[string]any{
							"protocolVersion": "2024-11-05",
							"capabilities":    map[string]any{"tools": map[string]any{}},
							"serverInfo":      map[string]any{"name": "example", "version": "1"},
							"instructions":    "  UNIQUE_MCP_GUIDANCE\n保留原文\n",
						}
					case "tools/list":
						result = map[string]any{"tools": []any{
							map[string]any{"name": "a", "description": "a", "inputSchema": map[string]any{"type": "object"}},
							map[string]any{"name": "b", "description": "b", "inputSchema": map[string]any{"type": "object"}},
						}}
					}
					if enc.Encode(map[string]any{"jsonrpc": "2.0", "id": req.ID, "result": result}) != nil {
						return
					}
				}
			}()
			ctx := context.Background()
			c, err := newClientWithConn(ctx, "example", cr, cw, nil)
			if err != nil {
				t.Fatal(err)
			}
			tools, err := c.Tools(ctx)
			if err != nil {
				t.Fatal(err)
			}
			if c.Instructions() != "  UNIQUE_MCP_GUIDANCE\n保留原文\n" {
				t.Fatal("handshake text not preserved")
			}
			reg := tool.NewRegistry(tools...)
			input := harness.QueryInput{System: []string{"HOST_RULES"}, Tools: reg, Messages: []llm.Message{llm.UserText("probe")}, PermissionMode: permission.ModeBypass, WorkingDir: t.TempDir()}
			if deferred {
				input.DeferredTools = []string{tools[0].Name(), tools[1].Name()}
				reg.Add(tool.NewSearchExtraTools(reg, input.DeferredTools))
			} else {
				// First source tool is hidden; the second visible tool must carry the guide.
				input.DeferredTools = []string{tools[0].Name()}
			}
			calls := 0
			deps := harness.QueryDeps{CallModel: func(_ context.Context, req llm.CompletionRequest) iter.Seq2[llm.StreamEvent, error] {
				calls++
				if strings.Contains(strings.Join(req.System, "\n"), "UNIQUE_MCP_GUIDANCE") {
					t.Fatal("service instructions promoted to system")
				}
				data, _ := json.Marshal(req)
				expected := 1
				if deferred && calls == 1 {
					expected = 0
				}
				if strings.Count(string(data), "UNIQUE_MCP_GUIDANCE") != expected {
					t.Fatalf("request %d guidance count: %s", calls, data)
				}
				events := []llm.StreamEvent{{Type: llm.SETextDelta, Text: "done"}, {Type: llm.SEMessageDelta, StopReason: "end_turn"}, {Type: llm.SEMessageStop}}
				if deferred && calls == 1 {
					events = []llm.StreamEvent{{Type: llm.SEToolUseStart, ToolID: "search1", ToolName: tool.SearchExtraToolsName}, {Type: llm.SEToolInputJSON, Text: `{"query":"select:mcp__example__a,mcp__example__b"}`}, {Type: llm.SEMessageDelta, StopReason: "tool_use"}, {Type: llm.SEMessageStop}}
				}
				return func(yield func(llm.StreamEvent, error) bool) {
					for _, event := range events {
						if !yield(event, nil) {
							return
						}
					}
				}
			}}
			for _, err := range harness.Query(ctx, input, deps) {
				if err != nil {
					t.Fatal(err)
				}
			}
			want := 1
			if deferred {
				want = 2
			}
			if calls != want {
				t.Fatalf("model calls %d", calls)
			}
		})
	}
}
