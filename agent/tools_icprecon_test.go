package agent

import (
	"context"
	"encoding/json"
	"strings"
	"testing"

	actool "github.com/Autumn-27/norma/tool"
)

func callICPTool(t *testing.T, tool actool.CoreTool, args map[string]any) string {
	t.Helper()
	in, _ := json.Marshal(args)
	res, err := tool.Call(context.Background(), in, nil)
	if err != nil {
		t.Fatalf("call %s: %v", tool.Name(), err)
	}
	return res.Flatten()
}

// icp_filing_search 必须进入三个执行 Agent 的工具集；空关键词报错；无注入时明确提示未启用。
func TestICPFilingToolRegisteredAndValidates(t *testing.T) {
	ts := NewToolSet(nil, "worker")
	for name, list := range map[string][]actool.CoreTool{
		"planner":   ts.PlannerTools(),
		"worker":    ts.WorkerTools(),
		"mainagent": ts.MainAgentTools(),
	} {
		found := false
		for _, tl := range list {
			if tl.Name() == "icp_filing_search" {
				found = true
				if !strings.Contains(tl.Description(), "综合备案查询") || !strings.Contains(tl.Description(), "小程序") {
					t.Errorf("%s 中的 icp_filing_search 描述缺少综合备案/小程序说明", name)
				}
			}
		}
		if !found {
			t.Errorf("%s 缺少 icp_filing_search", name)
		}
	}
	ts2 := NewToolSet(nil, "worker")
	if out := callICPTool(t, ts2.icpFilingSearch(), map[string]any{}); !strings.Contains(out, "keyword 不能为空") {
		t.Fatalf("空关键词应报错: %s", out)
	}
	prev := icpFilingSearcher
	icpFilingSearcher = nil
	t.Cleanup(func() { icpFilingSearcher = prev })
	if out := callICPTool(t, ts2.icpFilingSearch(), map[string]any{"keyword": "测试公司"}); !strings.Contains(out, "未启用") {
		t.Fatalf("未注入实现应提示未启用: %s", out)
	}
}

// 默认 limit / types 透传正确，数组与逗号字符串两种 types 都接受。
func TestICPFilingToolArgs(t *testing.T) {
	prev := icpFilingSearcher
	t.Cleanup(func() { icpFilingSearcher = prev })
	var gotKeyword string
	var gotTypes []string
	var gotLimit int
	icpFilingSearcher = func(_ context.Context, keyword string, types []string, limit int) (string, error) {
		gotKeyword, gotTypes, gotLimit = keyword, types, limit
		return `{"provider":"icp","hits":[]}`, nil
	}
	ts := NewToolSet(nil, "worker")
	out := callICPTool(t, ts.icpFilingSearch(), map[string]any{"keyword": "小米科技"})
	if !strings.Contains(out, `"provider":"icp"`) {
		t.Fatalf("结果应原样返回 JSON: %s", out)
	}
	if gotKeyword != "小米科技" || len(gotTypes) != 0 || gotLimit != 30 {
		t.Fatalf("默认参数透传不对: kw=%q types=%v limit=%d", gotKeyword, gotTypes, gotLimit)
	}
	_ = callICPTool(t, ts.icpFilingSearch(), map[string]any{"keyword": "x.com", "types": []string{"web", "mapp"}, "limit": 500})
	if len(gotTypes) != 2 || gotTypes[0] != "web" || gotLimit != 100 {
		t.Fatalf("数组 types/limit 夹取不对: %v %d", gotTypes, gotLimit)
	}
	_ = callICPTool(t, ts.icpFilingSearch(), map[string]any{"keyword": "某公司", "types": "web,app,mapp"})
	if strings.Join(gotTypes, ",") != "web,app,mapp" {
		t.Fatalf("字符串 types 解析不对: %v", gotTypes)
	}
	if out := callICPTool(t, ts.icpFilingSearch(), map[string]any{"keyword": "x", "types": map[string]any{"a": 1}}); !strings.Contains(out, "types 格式错误") {
		t.Fatalf("非法 types 应报错: %s", out)
	}
}
