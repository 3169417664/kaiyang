package guard

// WAF 拦截识别（移植自 ARTEX「优化版」L5 的 guard/waf.go）。
//
// 原来的 guard.postToolUse 只把 Bash 结果分类成 blocked/error/ok 计数（Observer/G5），
// 计数器没人读——worker 被 WAF 拦了之后仍然自己瞎试。这里把「分类」升级成
// 「分类 + 给出绕过矩阵」：用 wafcore 从工具输出里判拦截类型与厂商，命中就把
// 可直接跑的命令矩阵交给调用方（agent/wafinject.go 负责按次回灌）。
//
// 依赖方向：guard → wafcore 单向；agent → wafcore 也直接依赖。没有循环。

import (
	"regexp"
	"strings"

	"github.com/3169417664/kaiyang/wafcore"
)

// 从 Bash 工具输出里抓状态码与常见指纹。输出是纯文本（curl -i / -v / python 打印），
// 不是结构化 HTTP，所以这里只做保守抽取：
//   - `HTTP/1.1 403` / `code=403` / `status: 403` → status
//   - 头部行（`cf-ray: ...`）→ header
//   - 其余全当 body
var reStatusLine = regexp.MustCompile(`(?im)(?:^HTTP/[0-9.]+\s+|(?:\bcode|\bstatus)[=: ]+)(\d{3})\b`)

// InterceptSource 是从工具输出里恢复出的一次响应。
type InterceptSource struct {
	Status int
	Header map[string]string
	Body   string
}

// ParseShellOutput 把 Bash 的文本输出尽量还原成 (status, headers, body)。
//
// 关键约束：只有当输出里【确实出现状态行】时，才把其后的 `k: v` 行当作响应头。
// 否则（例如 `curl: (52) Empty reply`）整段都算 body——不能把正文里碰巧出现的
// `content-type: text/html` 当成头去搜指纹，那会把 200 的正常页面误判成拦截。
func ParseShellOutput(out string) InterceptSource {
	src := InterceptSource{Header: map[string]string{}, Body: out}
	m := reStatusLine.FindStringSubmatchIndex(out)
	if m == nil {
		return src // 无状态行：status=0，body=全文
	}
	num := out[m[2]:m[3]]
	n := 0
	for _, c := range num {
		n = n*10 + int(c-'0')
	}
	src.Status = n
	// 状态行之后的部分才可能是头
	rest := out[m[1]:]
	if i := strings.Index(rest, "\n\n"); i >= 0 {
		rest = rest[:i] // 头区结束于空行
	}
	for _, line := range strings.Split(rest, "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		k, v, ok := strings.Cut(line, ":")
		if !ok {
			continue
		}
		k = strings.ToLower(strings.TrimSpace(k))
		v = strings.TrimSpace(v)
		if k == "" || v == "" {
			continue
		}
		if _, exists := src.Header[k]; !exists {
			src.Header[k] = v
		}
	}
	return src
}

// AnalyzeShellOutput 判一次 Bash 输出是否被拦，命中则返回（判定, 矩阵文本）。
// 未命中返回 (Interception{}, "")。
//
// 矩阵文本已经包含「按顺序试、每条只改一个变量」的指令；不可重试的拦截
// （如 IP 封禁）会追加换层路径，避免在同一入口继续耗。
func AnalyzeShellOutput(out string) (wafcore.Interception, string) {
	if strings.TrimSpace(out) == "" {
		return wafcore.Interception{}, ""
	}
	src := ParseShellOutput(out)
	in := wafcore.DetectInterception(src.Status, src.Header, src.Body)
	if !in.IsIntercepted() {
		return in, ""
	}
	plan := wafcore.RenderBypassPlan(in, wafcore.BypassPlan(in))
	if !in.Retryable {
		plan += wafcore.RenderEscalation()
	}
	return in, plan
}
