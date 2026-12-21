package i18n

// 反向定位：把后端已存库/已拼好的中文文案在返回 UI 前翻译成当前实例语言。
//
// 机制：locales/zh-CN.json 里 srv.* 键的值就是代码里出现过的中文字面量（由
// web/.i18n-sweep/harvest_srv.py 采集）。运行时构建「中文字面量 → 键」反查表
// 与一条长度降序的交替正则；LocalizeZh 对整条消息做子串级替换——既能命中
// 完整错误文案，也能命中 fmt.Errorf 拼接后的静态片段。
//
// 只处理 srv.* 前缀键，避免把业务字典的短文案（如「取消」）误伤用户数据。

import (
	"regexp"
	"sort"
	"strings"
	"sync"
)

const revPrefix = "srv."

var (
	revOnce sync.Once
	revMap  map[string]string // zh literal -> key
	revRe   *regexp.Regexp
)

func buildRev() {
	revMap = map[string]string{}
	src := dicts["zh-CN"]
	lits := make([]string, 0, len(src))
	for k, v := range src {
		if !strings.HasPrefix(k, revPrefix) || v == "" {
			continue
		}
		revMap[v] = k
		lits = append(lits, regexp.QuoteMeta(v))
	}
	if len(lits) == 0 {
		return
	}
	// 长者优先：保证「最长匹配」语义（片段替换时不被短词先吃掉）。
	sort.Slice(lits, func(i, j int) bool { return len(lits[i]) > len(lits[j]) })
	revRe = regexp.MustCompile(strings.Join(lits, "|"))
}

var hanRe = regexp.MustCompile(`[一-鿿]`)

// LocalizeZh 把 msg 中已知的代码中文文案替换为 locale 文案；未知/无中文原样返回。
// locale 为空或 zh-CN 时直接返回（零开销快速路径）。
func LocalizeZh(locale, msg string) string {
	if msg == "" || !hanRe.MatchString(msg) {
		return msg
	}
	loc := NormalizeLocale(locale)
	if loc == "" || loc == "zh-CN" {
		return msg
	}
	if err := load(); err != nil {
		return msg
	}
	revOnce.Do(buildRev)
	if revRe == nil {
		return msg
	}
	return revRe.ReplaceAllStringFunc(msg, func(m string) string {
		return T(loc, revMap[m])
	})
}
