package agent

// WAF 拦截矩阵按次回灌（移植自 ARTEX「优化版」L7）。
//
// 问题：L5 把绕过矩阵放进了 worker 的【常驻】system 块 —— worker 知道有矩阵，但不知道
// 「这一次」被拦的是什么类型、该从第几条开始试。它要么自己再判一次，要么从头试。
//
// 解法（不改 SDK）：Bash 工具的结果可以携带 `Result.Extra`（独立的 user 消息，SDK 在
// tool_result 之后追加，见 harness/streaming.go extraMessages）。Skill 工具就是这么
// 注入指令的。所以这里把 Bash 包一层：
//   1. 执行原命令；
//   2. 用 wafcore 判这次输出；
//   3. 命中拦截 → 把「本响应判定 + 该从哪条开始 + 矩阵」作为 Extra 消息回灌；
//   4. 连续被拦同一条命令 ≥ 3 次 → 追加换层路径。
//
// 为什么不是改 hook：hook.Result 在 PostToolUse 上被丢弃（hook.Registry.PostToolUse 无返回值），
// 改 SDK 副作用大；包工具是官方支持的扩展点，且能与现有 DecorateTool 共存。

import (
	"context"
	"encoding/json"
	"strings"

	"github.com/3169417664/kaiyang/guard"
	"github.com/3169417664/kaiyang/wafcore"
	"github.com/Autumn-27/norma/llm"
	actool "github.com/Autumn-27/norma/tool"
)

// wafAware 是「每条命令被拦几次」的进程内计数（按命令去重），用于判断硬封与换层。
// 有意做成包级 + 有界：只保留最近 256 条命令，避免长任务里无界增长。
var (
	wafBlockedCount = map[string]int{}
	wafBlockedOrder []string
)

const wafBlockedCap = 256

// noteBlocked 记录一次拦截并返回该命令的累计次数。
func noteBlocked(key string) int {
	if _, ok := wafBlockedCount[key]; !ok {
		wafBlockedOrder = append(wafBlockedOrder, key)
		if len(wafBlockedOrder) > wafBlockedCap {
			oldest := wafBlockedOrder[0]
			wafBlockedOrder = wafBlockedOrder[1:]
			delete(wafBlockedCount, oldest)
		}
	}
	wafBlockedCount[key]++
	return wafBlockedCount[key]
}

// blockedTimes 读该命令已累计被拦次数（不增计数）。
func blockedTimes(key string) int { return wafBlockedCount[key] }

// wafBashKey 用命令的规范化前缀做去重键（同一条 curl 反复被拦算一次）。
func wafBashKey(cmd string) string {
	c := strings.Join(strings.Fields(cmd), " ")
	if len(c) > 160 {
		c = c[:160]
	}
	return c
}

// WithWAFInterception 把 Bash（以及任意 shell 工具）包成「执行 + 拦截回灌」。
// 非 Bash/shell 工具原样返回，零开销。
func WithWAFInterception(tools []actool.CoreTool) []actool.CoreTool {
	out := make([]actool.CoreTool, len(tools))
	for i, t := range tools {
		if !isShellTool(t.Name()) {
			out[i] = t
			continue
		}
		out[i] = &wafTool{CoreTool: t}
	}
	return out
}

// isShellTool 覆盖 ARTEX 里能产生目标流量/命令输出的工具。
func isShellTool(name string) bool {
	switch name {
	case "Bash", "bash":
		return true
	}
	return false
}

type wafTool struct{ actool.CoreTool }

// Call 执行原工具，命中拦截就把矩阵作为 Extra user 消息回灌。
func (w *wafTool) Call(ctx context.Context, in json.RawMessage, tc *actool.ToolContext) (actool.Result, error) {
	res, err := w.CoreTool.Call(ctx, in, tc)
	if err != nil {
		return res, err
	}
	out := res.Flatten()
	if strings.TrimSpace(out) == "" {
		return res, nil
	}
	// 从命令入参里取去重键（Bash 用 command，shell_send 用 text/input）。
	key := wafBashKey(rawCommand(in))
	// 复用 guard 的解析口径：状态行/头区判定与 guard 的 Observer 分类保持一致，
	// 免得同一段输出在两处得到不同结论。
	src := guard.ParseShellOutput(out)
	in2 := wafcore.DetectInterception(src.Status, src.Header, src.Body)
	if !in2.IsIntercepted() {
		return res, nil
	}
	times := noteBlocked(key)

	var b strings.Builder
	b.WriteString("【L7 拦截回灌（机器判定，不是猜测；照它走，别自己重试）】\n")
	b.WriteString("判定：" + in2.Summary() + "\n")
	b.WriteString("同一条命令累计被拦 " + wafItoa(times) + " 次。\n")
	if times >= 3 || !in2.Retryable {
		b.WriteString("\n这条入口已判硬封（≥3 次或不可重试）。不要再发同一条命令：\n")
		b.WriteString(wafcore.RenderEscalation())
	} else {
		b.WriteString("\n下一步从矩阵第 ")
		b.WriteString(wafItoa(times))
		b.WriteString(" 条开始（前面几条已试过）：\n")
		b.WriteString(wafcore.RenderBypassPlan(in2, wafcore.BypassPlan(in2)))
	}
	b.WriteString("\n（每换一条都必须写进 evidence.txt；换层成功后写 fact 说明哪层是通的。）")

	res.Extra = append(res.Extra, llm.UserText(b.String()))
	return res, nil
}

// rawCommand 从工具入参里取命令文本；取不到返回空串（去重会退化到整条命令、仍可用）。
func rawCommand(in json.RawMessage) string {
	if len(in) == 0 {
		return ""
	}
	var m map[string]any
	if json.Unmarshal(in, &m) != nil {
		return string(in)
	}
	for _, k := range []string{"command", "cmd", "text", "input", "raw"} {
		if v, ok := m[k].(string); ok && v != "" {
			return v
		}
	}
	return string(in)
}

func isHeaderName(k string) bool {
	for _, c := range k {
		if !(c >= 'a' && c <= 'z') && !(c >= '0' && c <= '9') && c != '-' {
			return false
		}
	}
	return len(k) > 0
}

func wafItoa(n int) string {
	if n == 0 {
		return "0"
	}
	neg := n < 0
	if neg {
		n = -n
	}
	var buf [20]byte
	i := len(buf)
	for n > 0 {
		i--
		buf[i] = byte('0' + n%10)
		n /= 10
	}
	if neg {
		i--
		buf[i] = '-'
	}
	return string(buf[i:])
}
