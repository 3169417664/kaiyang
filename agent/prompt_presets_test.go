package agent

import (
	"strings"
	"testing"
)

// 模板库的自洽性：能按 key 取到、正文非空、且必须是**可渲染的 Go 模板**
// （写错一个 {{ 就会在套用后渲染失败，必须在这层拦住）。
// plannerVarsForPresetTest 提供模板可能引用的全部变量，缺一个就会 missingkey 报错。
func plannerVarsForPresetTest() any {
	return map[string]string{
		"Goal": "示例目标", "Scope": "example.com", "AssetSummary": "1 个根域",
		"DataDir": "/data", "Now": "2026-01-01 00:00:00 CST",
		"ProxyAddr": "127.0.0.1:8788", "WorkerName": "w1",
		"FindingsSummary": "0", "EngagementDescription": "示例",
	}
}

func TestPromptPresetsAreRenderable(t *testing.T) {
	for _, key := range []string{"planner", "worker"} {
		ps := PromptPresets(key)
		if len(ps) == 0 {
			t.Fatalf("%s 没有内置模板", key)
		}
		for _, p := range ps {
			if strings.TrimSpace(p.Template) == "" {
				t.Errorf("%s/%s 正文为空", key, p.Name)
			}
			if p.Warnings == "" {
				t.Errorf("%s/%s 没写套用须知（跨平台工具差异必须提示）", key, p.Name)
			}
			if _, err := renderTmpl(p.Template, plannerVarsForPresetTest()); err != nil {
				t.Errorf("%s/%s 模板语法错误: %v", key, p.Name, err)
			}
		}
	}
	// 没有模板的 agent 返回空切片而不是 nil（前端少一次判空）。
	if got := PromptPresets("goals"); got == nil || len(got) != 0 {
		t.Errorf("goals 应返回空切片，实际 %#v", got)
	}
}
