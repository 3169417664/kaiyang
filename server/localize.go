package server

// 响应文案本地化边界（english-full-ui 批次）：
//
// writeErr 的 msg 与 writeJSON 返回体里「展示型字段」的中文，在离开进程前按
// 实例 ui_locale 做一次子串级翻译（i18n.LocalizeZh）。覆盖的来源包括
// writeErr 字面量、db/agent 层 errors.New/fmt.Errorf 透出的 err.Error()、
// autopilot 事件 Summary、通知标题——这些都不需要逐个调用点改写。
//
// 设计边界（务必保持）：
//   - 只翻译 localizeFields 白名单里的 JSON 字段。name/vuln_class/status 等
//     可编辑或会被回传过滤的字段刻意不在列——name 是拦截规则的迁移键，
//     vuln_class 会被前端当过滤参数回传，翻译它们会破坏数据与逻辑。
//   - 用户/agent 生成的中文内容（finding 正文、任务描述、prompt 文本）不在
//     srv.* 采集清单里，自然原样透传。
//   - 大于 localizeMaxBytes 的响应（transcript/文件内容/LLM 记录）整体跳过。

import (
	"github.com/3169417664/kaiyang/i18n"
)

const localizeMaxBytes = 512 * 1024

// localizeFields 是「纯展示、不会被回传当参数/键」的 JSON 字段名。
// 评估准则：可编辑但仅作文本存回（description/message/note/title）的可以翻
// （存回的是等价译文，不参与任何匹配）；会被当过滤参数、迁移键、或装着
// prompt/正文/文件内容的字段一律不许进白名单。
var localizeFields = map[string]bool{
	"error":           true,
	"message":         true,
	"summary":         true,
	"reason":          true,
	"note":            true,
	"title":           true,
	"detail":          true,
	"description":     true,
	"rule_name":       true,
	"decision_reason": true,
	"initial_reason":  true,
	"status_text":     true,
	"purpose":         true,
	"hint":            true,
	"reason_text":     true,
	"text":            true,
	"goal":            true,
	"task_source_summary": true,
	"llm_failover_reason": true,
}

// currentUILocale 给没有 Server 接收器的 writeJSON 用：直接读包级原子缓存。
// 未加载（测试/早期）时回落 zh-CN——LocalizeZh 对 zh-CN 是直通，零副作用。
func currentUILocale() string {
	if v, ok := uiLocaleLoc.Load().(string); ok && v != "" {
		return v
	}
	return "zh-CN"
}

// hasHanFast 粗扫整个 payload：无 CJK 字节即可完全跳过 unmarshal+遍历。
// 误判无代价——含其他 CJK 时 LocalizeZh 对未知串原样返回。
func hasHanFast(raw []byte) bool {
	for i := 0; i+2 < len(raw); i++ {
		b := raw[i]
		// 一-鿿 的 UTF-8 首字节范围 E4..E9；命中即按有中文处理。
		if b >= 0xE4 && b <= 0xE9 && raw[i+1]&0xC0 == 0x80 && raw[i+2]&0xC0 == 0x80 {
			return true
		}
	}
	return false
}

// localizeNode 递归遍历已解析的 JSON 值，翻译白名单字段的字符串。
func localizeNode(v any, loc string) any {
	switch t := v.(type) {
	case map[string]any:
		for k, x := range t {
			if s, ok := x.(string); ok && localizeFields[k] {
				t[k] = i18n.LocalizeZh(loc, s)
				continue
			}
			localizeNode(x, loc)
		}
	case []any:
		for _, x := range t {
			localizeNode(x, loc)
		}
	}
	return v
}
