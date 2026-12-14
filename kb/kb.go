// Package kb 是 ARTEX 的内置知识库。
//
// 数据来源：ARTEX-pro-2026.11 包内的 PostgreSQL 17/18 pgdata，
// 用本仓 pgheap（纯 Go 离线堆文件解析器，不需要启动 PG、不依赖 SysV 共享内存）
// 直接读表文件，再经 tools/clean_*.py 清洗成 JSONL。
//
// 规模（与 ARTEX-pro 官方功能介绍.html 的数字逐项对齐）：
//
//	weapons.jsonl   40,803 条  武器库（code/name/type/product/path/pre/tags/cve）
//	payloads.jsonl   6,693 条  Payload 弹药（id/src/path/section/cat/body）
//	nuclei.jsonl    11,096 条  Nuclei 模板索引（id/name/tags/sev/desc/path/author）
//	msf.jsonl        5,057 条  Metasploit 模块（path/kind/name/cve/platform/rank/desc）
//
// 设计（A+B 双轨）：
//   - A 轨：上面四个小库总计约 37MB，用 go:embed 打进二进制，
//     单文件自包含，启动即可检索，不需要外部数据目录。
//   - B 轨：CVE×CPE 309 万条、CVE 参考 136 万条等大库不进二进制，
//     走外部 SQLite（见 big.go），首次使用才建索引。
//
// 检索模型：
//   - 全量内存索引，启动时一次性构建，约 150ms（4 万条）。
//   - weapons 建倒排索引 token -> 记录下标；其余三张表建「路径/名称 -> 下标」直查表。
//   - 查询复杂度 O(命中 token 数 × 该 token 的倒排长度)，实际远快于线性扫。
package kb

import (
	"bufio"
	"bytes"
	_ "embed"
	"encoding/json"
	"sort"
	"strings"
	"sync"
)

//go:embed data/weapons.jsonl
var weaponsRaw []byte

//go:embed data/payloads.jsonl
var payloadsRaw []byte

//go:embed data/nuclei.jsonl
var nucleiRaw []byte

//go:embed data/msf.jsonl
var msfRaw []byte

// Weapon 是一条武器库记录。
type Weapon struct {
	Code     string `json:"code"`
	Name     string `json:"name"`
	Type     string `json:"type"`
	Product  string `json:"product"`
	Path     string `json:"path"`
	Pre      string `json:"pre"`
	Tags     string `json:"tags"`
	CVE      string `json:"cve"`
	Verified int    `json:"verified"`
	Hits     int    `json:"hits"`
	Misses   int    `json:"misses"`
	Reuse    int    `json:"reuse"`
}

// Payload 是一条 payload 弹药记录。
type Payload struct {
	ID      string `json:"id"`
	Src     string `json:"src"`
	Path    string `json:"path"`
	Section string `json:"section"`
	Cat     string `json:"cat"`
	Body    string `json:"body"`
}

// Nuclei 是一条 nuclei 模板索引。
type Nuclei struct {
	ID     string `json:"id"`
	Name   string `json:"name"`
	Tags   string `json:"tags"`
	Sev    string `json:"sev"`
	Desc   string `json:"desc"`
	Path   string `json:"path"`
	Author string `json:"author"`
}

// MSF 是一条 Metasploit 模块记录。
type MSF struct {
	Path     string `json:"path"`
	Kind     string `json:"kind"`
	Name     string `json:"name"`
	CVE      string `json:"cve"`
	Platform string `json:"platform"`
	Rank     string `json:"rank"`
	Desc     string `json:"desc"`
}

// Stats 是库的规模统计。
type Stats struct {
	Weapons  int `json:"weapons"`
	Payloads int `json:"payloads"`
	Nuclei   int `json:"nuclei"`
	MSF      int `json:"msf"`
}

var (
	once sync.Once

	weapons  []Weapon
	payloads []Payload
	nucleis  []Nuclei
	msfMods  []MSF

	wInv    map[string][]int32 // token -> weapons 下标
	payIdx  map[string]int32   // path 小写 -> payloads 下标
	nucIdx  map[string]int32   // path 小写 -> nuclei 下标
	msfIdx  map[string]int32   // path 小写 -> msf 下标
	nucTags map[string][]int32 // tag -> nuclei 下标
	msfKind map[string][]int32 // kind -> msf 下标
)

// Load 懒加载并建索引。多次调用只执行一次。
func Load() {
	once.Do(func() {
		weapons = decodeJSONL[Weapon](weaponsRaw)
		payloads = decodeJSONL[Payload](payloadsRaw)
		nucleis = decodeJSONL[Nuclei](nucleiRaw)
		msfMods = decodeJSONL[MSF](msfRaw)

		wInv = make(map[string][]int32, len(weapons)*4)
		for i := range weapons {
			w := &weapons[i]
			bag := w.Code + " " + w.Name + " " + w.Type + " " + w.Product + " " + w.Tags + " " + w.CVE
			seen := make(map[string]struct{}, 16)
			for _, t := range tokenize(bag) {
				if _, dup := seen[t]; dup {
					continue
				}
				seen[t] = struct{}{}
				wInv[t] = append(wInv[t], int32(i))
			}
		}

		payIdx = make(map[string]int32, len(payloads))
		for i := range payloads {
			payIdx[strings.ToLower(payloads[i].Path)] = int32(i)
		}

		nucIdx = make(map[string]int32, len(nucleis))
		nucTags = make(map[string][]int32, 512)
		for i := range nucleis {
			n := &nucleis[i]
			nucIdx[strings.ToLower(n.Path)] = int32(i)
			for _, t := range strings.Split(n.Tags, ",") {
				t = strings.ToLower(strings.TrimSpace(t))
				if t == "" {
					continue
				}
				nucTags[t] = append(nucTags[t], int32(i))
			}
		}

		msfIdx = make(map[string]int32, len(msfMods))
		msfKind = make(map[string][]int32, 8)
		for i := range msfMods {
			m := &msfMods[i]
			msfIdx[strings.ToLower(m.Path)] = int32(i)
			k := strings.ToLower(m.Kind)
			if k != "" {
				msfKind[k] = append(msfKind[k], int32(i))
			}
		}
	})
}

// decodeJSONL 逐行解 JSON。
func decodeJSONL[T any](raw []byte) []T {
	var out []T
	sc := bufio.NewScanner(bytes.NewReader(raw))
	sc.Buffer(make([]byte, 0, 1<<20), 8<<20)
	for sc.Scan() {
		line := bytes.TrimSpace(sc.Bytes())
		if len(line) == 0 {
			continue
		}
		var v T
		if err := json.Unmarshal(line, &v); err != nil {
			continue
		}
		out = append(out, v)
	}
	return out
}

// tokenize 把一段文本切成检索 token：按空白与常见分隔符切，只留长度 >= 2。
func tokenize(s string) []string {
	f := func(r rune) bool {
		switch r {
		case ' ', '\t', '\n', '\r', ',', ';', '/', '\\', '-', '_', '.',
			'(', ')', '[', ']', '{', '}', ':', '|', '"', '\'', '=', '&', '?', '#', '@', '+', '*':
			return true
		}
		return false
	}
	var out []string
	for _, t := range strings.FieldsFunc(s, f) {
		t = strings.ToLower(strings.TrimSpace(t))
		if len([]rune(t)) >= 2 {
			out = append(out, t)
		}
	}
	return out
}

// Stats 返回各库条目数。
func Stats_() Stats {
	Load()
	return Stats{
		Weapons:  len(weapons),
		Payloads: len(payloads),
		Nuclei:   len(nucleis),
		MSF:      len(msfMods),
	}
}

// SearchWeapons 按 token 命中数降序返回武器，limit <= 0 表示不限。
//
// 排序：命中 token 数多的优先；平局按 Verified 降序，再按 Code 字典序，保证结果稳定。
func SearchWeapons(query string, limit int) []Weapon {
	Load()
	toks := tokenize(query)
	if len(toks) == 0 {
		return nil
	}
	score := make(map[int32]int, 64)
	for _, t := range toks {
		for _, idx := range wInv[t] {
			score[idx]++
		}
	}
	if len(score) == 0 {
		return nil
	}
	idxs := make([]int32, 0, len(score))
	for i := range score {
		idxs = append(idxs, i)
	}
	sort.Slice(idxs, func(a, b int) bool {
		ia, ib := idxs[a], idxs[b]
		if score[ia] != score[ib] {
			return score[ia] > score[ib]
		}
		if weapons[ia].Verified != weapons[ib].Verified {
			return weapons[ia].Verified > weapons[ib].Verified
		}
		return weapons[ia].Code < weapons[ib].Code
	})
	if limit > 0 && len(idxs) > limit {
		idxs = idxs[:limit]
	}
	out := make([]Weapon, len(idxs))
	for i, idx := range idxs {
		out[i] = weapons[idx]
	}
	return out
}

// FindCVE 精确查某个 CVE 关联的武器。
func FindCVE(cve string) []Weapon {
	Load()
	cve = strings.ToUpper(strings.TrimSpace(cve))
	if cve == "" {
		return nil
	}
	var out []Weapon
	for i := range weapons {
		if strings.EqualFold(weapons[i].CVE, cve) {
			out = append(out, weapons[i])
		}
	}
	return out
}

// ByType 按类型（rce/sqli/xss/upload/...）筛选，limit <= 0 不限。
func ByType(typ string, limit int) []Weapon {
	Load()
	typ = strings.ToLower(strings.TrimSpace(typ))
	if typ == "" {
		return nil
	}
	var out []Weapon
	for i := range weapons {
		if weapons[i].Type == typ {
			out = append(out, weapons[i])
			if limit > 0 && len(out) >= limit {
				break
			}
		}
	}
	return out
}

// Types 返回所有类型及其数量（按数量降序）。
func Types() map[string]int {
	Load()
	m := make(map[string]int, 32)
	for i := range weapons {
		m[weapons[i].Type]++
	}
	return m
}

// Payloads 返回全部 payload。
func Payloads() []Payload {
	Load()
	return payloads
}

// PayloadByPath 按文件路径精确查 payload 组。
func PayloadByPath(path string) []Payload {
	Load()
	want := strings.ToLower(strings.TrimSpace(path))
	var out []Payload
	for i := range payloads {
		if strings.ToLower(payloads[i].Path) == want {
			out = append(out, payloads[i])
		}
	}
	return out
}

// SearchPayload 在 payload 的 path/section/cat/source 里做子串匹配。
func SearchPayload(q string, limit int) []Payload {
	Load()
	q = strings.ToLower(strings.TrimSpace(q))
	if q == "" {
		return nil
	}
	var out []Payload
	for i := range payloads {
		p := &payloads[i]
		if strings.Contains(strings.ToLower(p.Path), q) ||
			strings.Contains(strings.ToLower(p.Section), q) ||
			strings.Contains(strings.ToLower(p.Cat), q) ||
			strings.Contains(strings.ToLower(p.Src), q) {
			out = append(out, *p)
			if limit > 0 && len(out) >= limit {
				break
			}
		}
	}
	return out
}

// NucleiTemplates 返回全部 nuclei 模板。
func NucleiTemplates() []Nuclei {
	Load()
	return nucleis
}

// NucleiByTag 按 tag 查模板，limit <= 0 不限。
func NucleiByTag(tag string, limit int) []Nuclei {
	Load()
	tag = strings.ToLower(strings.TrimSpace(tag))
	idxs := nucTags[tag]
	var out []Nuclei
	for _, i := range idxs {
		out = append(out, nucleis[i])
		if limit > 0 && len(out) >= limit {
			break
		}
	}
	return out
}

// SearchNuclei 在 name/desc/tags/path 里做子串匹配。
func SearchNuclei(q string, limit int) []Nuclei {
	Load()
	q = strings.ToLower(strings.TrimSpace(q))
	if q == "" {
		return nil
	}
	var out []Nuclei
	for i := range nucleis {
		n := &nucleis[i]
		if strings.Contains(strings.ToLower(n.Name), q) ||
			strings.Contains(strings.ToLower(n.Tags), q) ||
			strings.Contains(strings.ToLower(n.Desc), q) ||
			strings.Contains(strings.ToLower(n.Path), q) {
			out = append(out, *n)
			if limit > 0 && len(out) >= limit {
				break
			}
		}
	}
	return out
}

// MSFModules 返回全部 Metasploit 模块。
func MSFModules() []MSF {
	Load()
	return msfMods
}

// MSFByKind 按 kind（auxiliary/exploit/payload/post/encoder/nop/evasion）筛选。
func MSFByKind(kind string, limit int) []MSF {
	Load()
	kind = strings.ToLower(strings.TrimSpace(kind))
	var out []MSF
	for _, i := range msfKind[kind] {
		out = append(out, msfMods[i])
		if limit > 0 && len(out) >= limit {
			break
		}
	}
	return out
}

// SearchMSF 在 path/name/desc 里做子串匹配。
func SearchMSF(q string, limit int) []MSF {
	Load()
	q = strings.ToLower(strings.TrimSpace(q))
	if q == "" {
		return nil
	}
	var out []MSF
	for i := range msfMods {
		m := &msfMods[i]
		if strings.Contains(strings.ToLower(m.Name), q) ||
			strings.Contains(strings.ToLower(m.Path), q) ||
			strings.Contains(strings.ToLower(m.Desc), q) {
			out = append(out, *m)
			if limit > 0 && len(out) >= limit {
				break
			}
		}
	}
	return out
}

// Summary 返回一行人类可读的规模描述，供 system prompt 注入。
func Summary() string {
	s := Stats_()
	return "知识库：武器 " + itoa(s.Weapons) + " 条 / Payload " + itoa(s.Payloads) +
		" 条 / Nuclei " + itoa(s.Nuclei) + " 条 / MSF " + itoa(s.MSF) + " 条"
}

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	var b [20]byte
	i := len(b)
	neg := n < 0
	if neg {
		n = -n
	}
	for n > 0 {
		i--
		b[i] = byte('0' + n%10)
		n /= 10
	}
	if neg {
		i--
		b[i] = '-'
	}
	return string(b[i:])
}
