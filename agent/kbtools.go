package agent

// L10-B · kb 工具的注册层（kbtools.go）
//
// kbinject.go 只提供实现函数（KBWeapon/KBNuclei/KBMSF），这里负责把三个工具
// 注册成 actool.CoreTool，让模型真正能调到。
//
// 三个工具都是只读 + 可并发：
//   - kb_weapon：查 40,803 条武器库（按产品名/关键词/CVE/类型）
//   - kb_nuclei：查 11,096 条 nuclei 模板（按 tag/关键词）
//   - kb_msf：查 5,057 条 Metasploit 模块（按 kind/关键词）
//
// 为什么三个工具都要给 worker 和 planner：
//   - planner 派活前要知道「这个产品有没有现成路径」，否则派出去的 intent 是空壳
//   - worker 执行时要拿具体 path/payload，否则只能靠记忆编
//
// 输出体积控制：默认 limit=10 条，每条只返回检索必需字段（不含完整 body），
// 避免一次查库把上下文塞满。需要原文再用 kb_payload 按 id 取。

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"

	actool "github.com/Autumn-27/norma/tool"
)

// kbWeaponTool 注册 kb_weapon。
//
// 三种模式互斥，按 cve > type > query 优先级；三者都空时返回错误提示（不静默返回空）。
func (t *ToolSet) kbWeaponTool() actool.CoreTool {
	return readTool("kb_weapon",
		"查询内置武器库（40,803 条，离线）。三种用法择一：\n"+
			"- cve=\"CVE-2021-44228\"：按 CVE 编号精确查\n"+
			"- type=\"rce\"：按漏洞类型批量查（rce/sqli/xss/upload/lfi/ssrf/overflow/privesc/info_leak/authbypass/deserialization）\n"+
			"- query=\"泛微 bsh\"：按产品名或漏洞关键词检索（支持中文产品名，也支持 weaver/yonyou 这类英文名）\n"+
			"返回 code/name/type/product/path/pre/tags/cve。path 与 pre 是**线索不是结论**，必须实测；查不到时返回值里带 hint 告诉你换什么词重试。",
		obj(map[string]any{
			"query": str("产品名或漏洞关键词，如「泛微 bsh」「spring gateway」「log4shell」"),
			"cve":   str("CVE 编号，如 CVE-2021-44228（与 query/type 三选一）"),
			"type":  str("漏洞类型，如 rce/sqli/xss/upload/lfi/ssrf/overflow/privesc/info_leak"),
			"limit": intp("返回条数上限，默认 10，最大 50"),
		}),
		func(_ context.Context, in json.RawMessage) (actool.Result, error) {
			var a struct {
				Query string `json:"query"`
				CVE   string `json:"cve"`
				Type  string `json:"type"`
				Limit int    `json:"limit"`
			}
			if err := json.Unmarshal(in, &a); err != nil {
				return actool.Text("参数解析失败: " + err.Error()), nil
			}
			if strings.TrimSpace(a.Query) == "" && strings.TrimSpace(a.CVE) == "" && strings.TrimSpace(a.Type) == "" {
				return actool.Text("至少给一个参数：query（关键词）/ cve（CVE 编号）/ type（漏洞类型）。" +
					"例：kb_weapon{type:\"rce\",limit:5} 或 kb_weapon{cve:\"CVE-2021-44228\"}"), nil
			}
			limit := a.Limit
			if limit <= 0 {
				limit = 10
			}
			if limit > 50 {
				limit = 50
			}
			return jsonResult(KBWeapon(a.Query, a.CVE, a.Type, limit))
		})
}

// kbNucleiTool 注册 kb_nuclei。
func (t *ToolSet) kbNucleiTool() actool.CoreTool {
	return readTool("kb_nuclei",
		"查询内置 Nuclei 模板索引（11,096 条，离线）。用 tag（如 log4j/spring/redis/jenkins/confluence/cve）或模板名关键词检索。"+
			"返回 id/name/tags/sev/desc/path/author。拿到 path 后可直接 `nuclei -t <path> -u TARGET` 跑；"+
			"sev 是官方严重度（info/low/medium/high/critical），用于排序先打哪个。",
		obj(map[string]any{
			"tag":   str("模板标签，小写单词，如 log4j/spring/redis/jenkins"),
			"query": str("模板名或描述关键词，如「weblogic」「deserialization」"),
			"limit": intp("返回条数上限，默认 10，最大 50"),
		}),
		func(_ context.Context, in json.RawMessage) (actool.Result, error) {
			var a struct {
				Tag   string `json:"tag"`
				Query string `json:"query"`
				Limit int    `json:"limit"`
			}
			if err := json.Unmarshal(in, &a); err != nil {
				return actool.Text("参数解析失败: " + err.Error()), nil
			}
			if strings.TrimSpace(a.Tag) == "" && strings.TrimSpace(a.Query) == "" {
				return actool.Text("至少给 tag 或 query。例：kb_nuclei{tag:\"log4j\"} 或 kb_nuclei{query:\"weblogic\"}"), nil
			}
			limit := a.Limit
			if limit <= 0 {
				limit = 10
			}
			if limit > 50 {
				limit = 50
			}
			return jsonResult(KBNuclei(a.Tag, a.Query, limit))
		})
}

// kbMSFTool 注册 kb_msf。
func (t *ToolSet) kbMSFTool() actool.CoreTool {
	return readTool("kb_msf",
		"查询内置 Metasploit 模块索引（5,057 条，离线）。用 kind（exploit/auxiliary/payload/post/encoder/nop）或模块名关键词检索。"+
			"返回 path/kind/name/cve/platform/rank/desc。path 可直接 `msfconsole -x \"use <path>\"`；"+
			"rank 是官方评级（excellent/great/good/normal/average/low/manual），rank 越高越稳。",
		obj(map[string]any{
			"kind":  str("模块类型：exploit/auxiliary/payload/post/encoder/nop/evasion"),
			"query": str("模块名或目标关键词，如「smb」「webdav」「tomcat」"),
			"limit": intp("返回条数上限，默认 10，最大 50"),
		}),
		func(_ context.Context, in json.RawMessage) (actool.Result, error) {
			var a struct {
				Kind  string `json:"kind"`
				Query string `json:"query"`
				Limit int    `json:"limit"`
			}
			if err := json.Unmarshal(in, &a); err != nil {
				return actool.Text("参数解析失败: " + err.Error()), nil
			}
			if strings.TrimSpace(a.Kind) == "" && strings.TrimSpace(a.Query) == "" {
				return actool.Text("至少给 kind 或 query。例：kb_msf{kind:\"exploit\",limit:5} 或 kb_msf{query:\"smb\"}"), nil
			}
			limit := a.Limit
			if limit <= 0 {
				limit = 10
			}
			if limit > 50 {
				limit = 50
			}
			return jsonResult(KBMSF(a.Kind, a.Query, limit))
		})
}

// kbPayloadTool 注册 kb_payload。
//
// 为什么单独一个：payload 的 body 可能有几千字符，混在检索里会撑爆上下文。
// 这里默认只返回元信息（id/path/section/cat），要原文才传 with_body=true。
func (t *ToolSet) kbPayloadTool() actool.CoreTool {
	return readTool("kb_payload",
		"查询内置 Payload 弹药库（6,693 条，离线）。按文件路径/章节/分类/来源关键词检索。"+
			"默认只返回元信息（id/path/section/cat），传 with_body=true 才返回正文（正文可能几千字符，谨慎使用）。"+
			"典型用法：拿到攻击类型后查具体命令串，如 kb_payload{query:\"command injection\"}。",
		obj(map[string]any{
			"query":     str("路径/章节/分类/来源关键词，如「IIS Machine」「command injection」「SSTI」"),
			"with_body": map[string]any{"type": "boolean", "description": "是否返回正文（默认 false，正文可能很长）"},
			"limit":     intp("返回条数上限，默认 8，最大 20"),
		}),
		func(_ context.Context, in json.RawMessage) (actool.Result, error) {
			var a struct {
				Query    string `json:"query"`
				WithBody bool   `json:"with_body"`
				Limit    int    `json:"limit"`
			}
			if err := json.Unmarshal(in, &a); err != nil {
				return actool.Text("参数解析失败: " + err.Error()), nil
			}
			if strings.TrimSpace(a.Query) == "" {
				return actool.Text("需要 query，例：kb_payload{query:\"command injection\"}"), nil
			}
			limit := a.Limit
			if limit <= 0 {
				limit = 8
			}
			if limit > 20 {
				limit = 20
			}
			rows := kbSearchPayloadMeta(a.Query, limit, a.WithBody)
			return jsonResult(map[string]any{
				"total":   len(rows),
				"entries": rows,
			})
		})
}

// kbSearchPayloadMeta 返回 payload 的元信息（可选带 body）。
//
// withBody=false 时把 Body 置空再返回，避免 JSON 序列化把整段正文带出去。
func kbSearchPayloadMeta(q string, limit int, withBody bool) []map[string]any {
	raw := kbPayloadSearch(q, limit)
	out := make([]map[string]any, 0, len(raw))
	for _, p := range raw {
		m := map[string]any{
			"id":      p.ID,
			"path":    p.Path,
			"section": p.Section,
			"cat":     p.Cat,
			"src":     p.Src,
		}
		if withBody {
			m["body"] = p.Body
		} else if p.Body != "" {
			m["body_len"] = len(p.Body)
		}
		out = append(out, m)
	}
	return out
}

// KBTools 返回四个 kb 工具的集合（planner 与 worker 共用）。
func (t *ToolSet) KBTools() []actool.CoreTool {
	return []actool.CoreTool{
		t.kbWeaponTool(),
		t.kbNucleiTool(),
		t.kbMSFTool(),
		t.kbPayloadTool(),
	}
}

// KBToolNames 返回 kb 工具的名字清单，供自检与文档生成用。
//
// 需要一个不依赖 ToolSet 实例的入口：ToolSet 的方法需要 store 等依赖，
// 而验证脚本只想确认「这几个工具是否存在且名字对得上」。
func KBToolNames() []string {
	return []string{"kb_weapon", "kb_nuclei", "kb_msf", "kb_payload"}
}

// KBStatsText 返回一行库规模，供启动日志与 /api/kb 用。
func KBStatsText() string {
	return fmt.Sprintf("kb: %s", kbSummaryLine())
}
