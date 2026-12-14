package agent

// 内置武器库检索与提示词注入（移植自 ARTEX「优化版」L10 A 轨）。
//
// 问题：L9 给了 148 个技能名，但技能是「方法论」。真实打靶时更常见的是
// 「目标跑的是泛微 e-cology，有没有现成路径」——这类问题技能答不了，
// 得靠 40,803 条武器库 + 6,693 条 payload + 11,096 条 nuclei + 5,057 条 msf。
//
// 做法：把 kb 的检索能力做成 agent 可调的工具（skill 之外的第二条腿），
// 同时在 system prompt 尾部注入一段「什么时候该查库」的指令 + 库规模。
//
// 三个工具：
//   kb_weapon   按产品/关键词/CVE 查武器库，返回 code/name/type/path/pre/tags
//   kb_nuclei   按 tag/关键词查 nuclei 模板，返回 path/sev/desc，便于直接 -t 跑
//   kb_msf      按关键词/kind 查 Metasploit 模块，返回 path/rank，便于 use
//
// 不查库的代价：模型只能靠记忆编 CVE 编号和路径，命中率低且容易幻觉。

import (
	"fmt"
	"strings"

	"github.com/3169417664/kaiyang/kb"
)

// KBPrompt 返回注入 planner/worker system 的库指令段。
//
// 设计原则：
//   - 只说「什么时候查、怎么查、查完干什么」，不抄数据（数据在工具里）
//   - 给 3 个真实可用的调用示例，模型照着改比照着理解更快
//   - 明确「查不到就换关键词再查一次」，避免模型查一次空结果就放弃
func KBPrompt() string {
	var b strings.Builder
	b.WriteString("\n## 内置武器库（离线，直接查，不要靠记忆编 CVE/路径）\n\n")
	b.WriteString(kb.Summary() + "\n\n")
	b.WriteString("遇到下列情况**先查库再动手**：\n")
	b.WriteString("1. 指纹识别出具体产品（泛微/用友/致远/通达/Spring/Nacos/Confluence/Jenkins/Docker/K8s/Redis/…）→ 查武器库拿现成利用路径\n")
	b.WriteString("2. 拿到 CVE 编号 → 查该 CVE 有没有武器条目与 nuclei 模板\n")
	b.WriteString("3. 需要具体 payload（命令注入串/SSTI/反序列化链）→ 查 payload 库拿原文\n")
	b.WriteString("4. 需要批量扫某类漏洞 → 查 nuclei 模板拿 -t 路径\n")
	b.WriteString("5. 需要现成 exploit 模块 → 查 msf 模块拿 use 路径\n\n")
	b.WriteString("工具与参数：\n")
	b.WriteString("- `kb_weapon{query}` / `kb_weapon{cve}` / `kb_weapon{type}`：query 用产品名或漏洞名，type 用 rce/sqli/xss/upload/lfi/ssrf/overflow/privesc/info_leak\n")
	b.WriteString("- `kb_nuclei{tag}` / `kb_nuclei{query}`：tag 用 log4j/spring/redis/… ，query 用模板名关键词\n")
	b.WriteString("- `kb_msf{query}` / `kb_msf{kind}`：kind 用 exploit/auxiliary/payload/post\n\n")
	b.WriteString("使用纪律：\n")
	b.WriteString("- 一次只查 1~2 个关键词，命中后立刻拿 path 去验证，不要连查十个词\n")
	b.WriteString("- 查不到就换同义词再查一次（泛微→weaver/ecology，用友→yonyou/nc，通达→tongda）\n")
	b.WriteString("- 库里的 path/pre 是**线索不是结论**：必须实测，返回 404/403 就要换条目\n")
	b.WriteString("- 工具返回空列表时不要编造条目，直接说「库中无该条目」并换侦察方向\n")
	return b.String()
}

// KBWeaponResult 是 kb_weapon 的返回结构。
type KBWeaponResult struct {
	Total   int         `json:"total"`
	Entries []kb.Weapon `json:"entries"`
	Hint    string      `json:"hint,omitempty"`
}

// KBWeapon 是 kb_weapon 工具的实现。
//
// 三种查询模式互斥，按优先级：cve > type > query。
func KBWeapon(query, cve, typ string, limit int) KBWeaponResult {
	if limit <= 0 {
		limit = 10
	}
	var out []kb.Weapon
	var mode string

	switch {
	case strings.TrimSpace(cve) != "":
		mode = "cve"
		out = kb.FindCVE(cve)
	case strings.TrimSpace(typ) != "":
		mode = "type"
		out = kb.ByType(typ, limit)
	default:
		mode = "query"
		out = kb.SearchWeapons(query, limit)
	}

	res := KBWeaponResult{Total: len(out), Entries: out}
	if len(out) == 0 {
		switch mode {
		case "cve":
			res.Hint = "库内无该 CVE 条目。换查 nuclei 模板：kb_nuclei{query:\"CVE 编号\"}；仍空则说明该 CVE 未收录，改用通用侦察。"
		case "type":
			res.Hint = "该类型无条目。类型值应为 rce/sqli/xss/upload/lfi/ssrf/overflow/privesc/info_leak/authbypass/deserialization，可用 kb_weapon{query:\"*\"} 先看有哪些类型。"
		default:
			res.Hint = "未命中。换同义词重查（泛微→weaver/ecology；用友→yonyou；通达→tongda；致远→seeyon），或只用一个核心词（产品名）重查。"
		}
	}
	return res
}

// KBNucleiResult 是 kb_nuclei 的返回结构。
type KBNucleiResult struct {
	Total   int         `json:"total"`
	Entries []kb.Nuclei `json:"entries"`
	Hint    string      `json:"hint,omitempty"`
}

// KBNuclei 是 kb_nuclei 工具的实现：tag 优先，否则走关键词。
func KBNuclei(tag, query string, limit int) KBNucleiResult {
	if limit <= 0 {
		limit = 10
	}
	var out []kb.Nuclei
	if strings.TrimSpace(tag) != "" {
		out = kb.NucleiByTag(tag, limit)
		if len(out) == 0 {
			// tag 没命中时退化到关键词，避免模型空手而归
			out = kb.SearchNuclei(tag, limit)
		}
	} else {
		out = kb.SearchNuclei(query, limit)
	}
	res := KBNucleiResult{Total: len(out), Entries: out}
	if len(out) == 0 {
		res.Hint = "未命中。tag 用小写单词（log4j/spring/redis/jenkins/confluence/nginx），或改用模板名关键词。"
	}
	return res
}

// KBMSFResult 是 kb_msf 的返回结构。
type KBMSFResult struct {
	Total   int      `json:"total"`
	Entries []kb.MSF `json:"entries"`
	Hint    string   `json:"hint,omitempty"`
}

// KBMSF 是 kb_msf 工具的实现：kind 优先，否则走关键词。
func KBMSF(kind, query string, limit int) KBMSFResult {
	if limit <= 0 {
		limit = 10
	}
	var out []kb.MSF
	if strings.TrimSpace(kind) != "" {
		out = kb.MSFByKind(kind, limit)
	} else {
		out = kb.SearchMSF(query, limit)
	}
	res := KBMSFResult{Total: len(out), Entries: out}
	if len(out) == 0 {
		res.Hint = "未命中。kind 用 exploit/auxiliary/payload/post/encoder/nop，或改用模块名关键词（smb/http/ssh/webdav）。"
	}
	return res
}

// kbPayloadSearch 是对 kb.SearchPayload 的薄包装，供 kbtools.go 使用。
//
// 单独抽一层的原因：kbtools.go 只需要「拿 []kb.Payload」，不希望把 kb 包
// 直接引入（保持 agent 对 kb 的依赖集中在本文件，方便日后换实现）。
func kbPayloadSearch(q string, limit int) []kb.Payload {
	return kb.SearchPayload(q, limit)
}

// kbSummaryLine 返回库规模一行（供 KBStatsText 拼接）。
func kbSummaryLine() string {
	s := kb.Stats_()
	return fmt.Sprintf("武器 %d / Payload %d / Nuclei %d / MSF %d",
		s.Weapons, s.Payloads, s.Nuclei, s.MSF)
}

// KBTypesLine 返回类型分布的一行摘要，供 prompt 里列可用 type 值。
func KBTypesLine() string {
	types := kb.Types()
	if len(types) == 0 {
		return ""
	}
	type kv struct {
		k string
		v int
	}
	var arr []kv
	for k, v := range types {
		arr = append(arr, kv{k, v})
	}
	// 简单插入排序，数量降序，避免多引一个 sort
	for i := 1; i < len(arr); i++ {
		for j := i; j > 0 && arr[j].v > arr[j-1].v; j-- {
			arr[j], arr[j-1] = arr[j-1], arr[j]
		}
	}
	var parts []string
	for i, e := range arr {
		if i >= 12 {
			break
		}
		parts = append(parts, fmt.Sprintf("%s(%d)", e.k, e.v))
	}
	return strings.Join(parts, " ")
}
