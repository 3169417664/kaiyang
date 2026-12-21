package tool

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
)

func serviceTool(name, prompt string) CoreTool {
	return Build(Spec{Name: name, Description: "probe", Prompt: prompt, Schema: map[string]any{"type": "object"}})
}

func TestMCPInstructionsGroupingAndFiltering(t *testing.T) {
	original := "  original\nservice guide → 中文\n"
	prompt := MCPServerPrompt("example", original)
	a, b := serviceTool("mcp__example__a", prompt), serviceTool("mcp__example__b", prompt)
	reg := NewRegistry(a, b)
	all := reg.Schemas()
	if !strings.HasSuffix(all[0].Description, original) || strings.Contains(all[1].Description, original) {
		t.Fatalf("guidance lost or repeated: %+v", all)
	}
	visible := reg.SchemasExcept([]string{a.Name()})
	if len(visible) != 1 || !strings.HasSuffix(visible[0].Description, original) {
		t.Fatalf("filtered carrier lost guidance: %+v", visible)
	}
	// Different services or updated instructions have distinct identities.
	three := SchemasForTools([]CoreTool{a, serviceTool("mcp__other__a", MCPServerPrompt("other", original)), serviceTool("mcp__example__c", MCPServerPrompt("example", "new revision"))})
	for _, s := range three {
		if strings.Contains(s.Description, "included with") {
			t.Fatalf("incorrect deduplication: %+v", three)
		}
	}
	for _, p := range []string{"ordinary prompt", "MCP service instructions for not-json:\noriginal", MCPServerPrompt("other", original)} {
		got := SchemasForTools([]CoreTool{serviceTool("mcp__example__a", p), serviceTool("mcp__example__b", p)})
		for _, s := range got {
			if !strings.HasSuffix(s.Description, p) {
				t.Fatalf("ordinary or mismatched prompt changed: %q", s.Description)
			}
		}
	}
	if MCPServerPrompt("example", " \n\t") != "" {
		t.Fatal("empty instructions should not create guidance")
	}
}

func TestMCPInstructionsDiscoveryIsSelfContained(t *testing.T) {
	a := serviceTool("mcp__example__a", MCPServerPrompt("example", "SERVICE_GUIDANCE"))
	b := serviceTool("mcp__example__b", MCPServerPrompt("example", "SERVICE_GUIDANCE"))
	hidden := serviceTool("mcp__hidden__a", MCPServerPrompt("hidden", "HIDDEN_GUIDANCE"))
	reg := NewRegistry(a, b, hidden)
	search := NewSearchExtraTools(reg, []string{a.Name(), b.Name()})
	query := json.RawMessage(`{"query":"select:mcp__example__a,mcp__example__b,mcp__hidden__a"}`)
	result, _ := search.Call(context.Background(), query, nil)
	if strings.Count(result.Flatten(), "SERVICE_GUIDANCE") != 1 || strings.Contains(result.Flatten(), "HIDDEN_GUIDANCE") {
		t.Fatalf("bad scoped discovery: %s", result.Flatten())
	}
	// No global seen-state: a fresh search must remain self-contained after compaction.
	result, _ = search.Call(context.Background(), json.RawMessage(`{"query":"select:mcp__example__b"}`), nil)
	if strings.Count(result.Flatten(), "SERVICE_GUIDANCE") != 1 {
		t.Fatal("fresh search lost instructions")
	}
}
