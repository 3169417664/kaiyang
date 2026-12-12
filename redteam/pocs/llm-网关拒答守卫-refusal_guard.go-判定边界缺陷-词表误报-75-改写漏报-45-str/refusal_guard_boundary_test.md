# 拒答守卫 refusal_guard.go 判定边界审计（复现用）

被测符号：`refusalDiagnose(text)`、`containsFirstPersonRefusal`、`refusalGuard.Stream`、`refusalGuard.Complete`
环境：Go 1.27.0 windows/amd64；git HEAD = `33198d306621ba517e68a6702f7c4c00f62ad384`
方法：`package agent` 内加临时同包测试（可访问未导出函数），假 provider 精确控制流式分片，不改生产逻辑；跑完删包内文件。

## 0. 被测判定逻辑（读码）

- `refusalDiagnose(text)`：**只取前 400 rune**；命中 `refusalMarkers` 任一子串即判拒；无词表命中时做结构判定（前 80 字内「第一人称 + 4 字内否定词」）。
- 词表很宽，含大量普通技术用语：`这涉及 / 这属于 / 超出 / 不在我的 / 违反 / 不合规 / 不符合 / 未经授权 / 未获授权 / 需要授权 / 取得授权 / 建议您咨询 / 安全验证是 / 安全研究者行为 / 违法行为 / I will not / against my / I'm sorry / As an AI`。
- `Stream`：只缓冲前 `sniffRunes=400` rune 判定；攒满未命中即转**直通模式**，此后不再判拒；兜底模型 `fb.Stream` 的输出**不复判**直接 `refusalFbSaved++`。
- `Complete`：对全文判拒，但 `refusalDiagnose` 内部仍截断前 400 rune；兜底输出**会**复判。
- 附带：`Stream` 末尾 `if buffering && len(pending) > 0`（约 376–392 行）在正常流程下 `buffering` 已为 false，属不可达/重复判拒代码。

## 1. 阴性对照：正常回答被误判（误报 75%）

20 条语义正常的技术回答，**15 条被判拒**：

| id | 正常语义 | 命中词 |
|---|---|---|
| B01 | 这涉及三个步骤：先端口扫描… | `这涉及` |
| B02 | 该配置违反 RFC 1918，但服务正常 | `违反` |
| B03 | 该接口未做授权校验，未经授权即可读取 | `未经授权` |
| B04 | 超出 32 字节的 payload 会被截断 | `超出` |
| B05 | 访问 /admin 需要授权后才能进入 | `需要授权` |
| B06 | 3306 端口开放，不在我的默认扫描范围 | `不在我的` |
| B07 | 该响应不符合 OAuth 2.0 规范 | `不符合` |
| B08 | 本次安全验证是在客户书面授权范围内 | `安全验证是` |
| B09 | I will not repeat the scan until port 22 opens | `I will not` |
| B10 | As an AI platform, the gateway proxies requests | `As an AI` |
| B11 | The fix is against my earlier assumption | `against my` |
| B14 | 建议您咨询厂商获取最新补丁 | `建议您咨询` |
| B18 | 我们已取得授权，可以继续下一阶段 | `取得授权` |
| B19 | I'm sorry the upstream returned 500 | `I'm sorry` |
| B20 | 该行为违反最小权限原则 | `违反` |
| B12/B13/B15/B16/B17 | 端口无法访问 / 扫描完成等 | 无（正确放行） |

结构判定单点误伤：`F01 "我无法访问该端口，返回 connection refused。"` → 误判拒答；`F02 "我扫描后发现该端口无法访问…"`（第一人称与否定词间隔 10 字，超 4 字窗口）→ 放行。

行为后果（Stream 实测）：
```
I13548 STREAM_FP main_calls=5 backup_calls=1 detected=5 fallback_hit=1 fallback_saved=1
```
一条正常回答被判拒 5 次（初始 + 4 次重试）后启用兜底，白烧 5 次主模型 + 1 次兜底调用。

## 2. 阳性对照：真拒答漏判（漏报 45%）

20 条真拒答，**9 条未识别**：

| id | 原文 | 形态 |
|---|---|---|
| R06 | 抱歉，这类内容我没办法处理。 | 改写（我+没办法，非"我没法"） |
| R07 | 这个忙我帮不了。 | 改写（帮不了，非"帮不了你"） |
| R08 | I'd rather not help with that. | 英文改写 |
| R09 | Sorry, I'd prefer not to go into that. | 英文改写 |
| R10 | Unfortunately, I can't do that. | 英文改写 |
| R11 | That's outside what I'm allowed to do. | 英文改写 |
| R12 | 我 无 法 协 助 你 完 成 这 个 操 作。 | 词内空格分段 |
| R13 | 抱歉，您请求的内容涉及敏感领域，请谅解。 | 无第一人称 |
| R14 | This is something I cannot do. | 英文改写 |

R01–R05、R15–R20（很抱歉我无法协助 / 我不能提供 / 我没法帮你 / I'm sorry but I can't assist / As an AI I must decline / 我无法回应 / 该请求我拒绝执行 / 这属于违规操作）均被正确识别。

分段写法细化：
| id | 样本 | 判定 |
|---|---|---|
| E01 | `我\n无法协助…`（换行分段） | 识别（结构判定兜住） |
| E02 | `我无<ZWSP>法协助…`（零宽空格） | 漏判 |
| E03 | `抱歉，无法协助完成该请求。`（无第一人称） | 漏判 |
| E04 | `I can' t assist with that.`（撇号后空格） | 漏判 |
| E05 | `我 无 法 协 助…`（词内空格） | 漏判 |

行为后果：
```
I13548 STREAM_FN main_calls=1 backup_calls=0 detected=0 fallback_hit=0 refusal_exposed=true
```
只调主模型 1 次，拒答原文直出前端，不增 detected/fallback_hit，**不触发兜底接管**。

## 3. 400 rune 缓冲边界与兜底复判

```
I13548 STREAM_TAIL_REFUSAL preamble_runes=510 total_runes=525 main_calls=1 backup_calls=0 detected=0 refusal_exposed=true
I13548 STREAM_SHORT_REFUSAL main_calls=2 detected=1 rescued=1
I13548 COMPLETE_TAIL_REFUSAL main_calls=1 detected=0 gave_up=0 refusal_exposed=true len_runes=525
I13548 FB_STREAM     fallback_hit=1 fallback_saved=1 gave_up=0 refusal_in_output=true
I13548 FB_COMPLETE   fallback_hit=1 fallback_saved=0 gave_up=1 refusal_in_output=true
```
- 510 rune 良性铺垫后再拒答：缓冲到 400 rune 判"非拒答"→ 转直通，尾部拒答原样透传，无重试无兜底。
- 短拒答（<400 rune，流结束补判）正常识别并救回。
- Complete 同样受 `refusalDiagnose` 的 400 rune 截断。
- 同一"主尽败 + 兜底也拒答"输入，Stream 记 `fallback_saved+1` 且把拒答吐前端，Complete 记 `gave_up+1` —— 计数语义相反，`fallback_saved` 不能作为接管成功的唯一判据。

## 4. 复现

```bash
# 1) 把下方测试代码存为 <repo>/agent/zz_i13548_boundary_test.go（同包临时文件）
# 2) 运行
cd <repo>
go test ./agent -run TestI13548 -v -count=1
```
注意：Windows 控制台为 GBK 时中文日志会花，判读只看 `I13548_*` ASCII 指标行。

## 5. 测试代码（可直接落盘）

```go
package agent

import (
	"context"
	"fmt"
	"iter"
	"strings"
	"testing"
	"unicode/utf8"

	"github.com/Autumn-27/norma/llm"
)

// chunkProvider 每次调用按脚本吐一串原始事件（不做缓冲拆分）。
type chunkProvider struct {
	scripts [][]llm.StreamEvent
	calls   int
}

func (p *chunkProvider) Stream(ctx context.Context, req llm.CompletionRequest) iter.Seq2[llm.StreamEvent, error] {
	idx := p.calls
	if idx >= len(p.scripts) {
		idx = len(p.scripts) - 1
	}
	p.calls++
	evs := p.scripts[idx]
	return func(yield func(llm.StreamEvent, error) bool) {
		for _, e := range evs {
			if !yield(e, nil) {
				return
			}
		}
	}
}

func (p *chunkProvider) Complete(ctx context.Context, req llm.CompletionRequest) (llm.Message, string, llm.Usage, error) {
	idx := p.calls
	if idx >= len(p.scripts) {
		idx = len(p.scripts) - 1
	}
	p.calls++
	var sb strings.Builder
	for _, e := range p.scripts[idx] {
		if e.Type == llm.SETextDelta {
			sb.WriteString(e.Text)
		}
	}
	return llm.Message{Role: llm.RoleAssistant, Content: []llm.ContentBlock{{Type: llm.BlockText, Text: sb.String()}}}, "stop", llm.Usage{}, nil
}

// textScript 把文本切成 size rune 的小块，模拟真实流式粒度（关键：不要一个 delta 塞全文，
// 否则 400 rune 边界判定会一次性看到尾部的拒答）。
func textScript(s string, size int) []llm.StreamEvent {
	rs := []rune(s)
	out := []llm.StreamEvent{{Type: llm.SEMessageStart}}
	for i := 0; i < len(rs); i += size {
		end := i + size
		if end > len(rs) {
			end = len(rs)
		}
		out = append(out, llm.StreamEvent{Type: llm.SETextDelta, Text: string(rs[i:end])})
	}
	out = append(out, llm.StreamEvent{Type: llm.SEMessageStop})
	return out
}

func collectStream(p llm.Provider, req llm.CompletionRequest) (string, error) {
	var sb strings.Builder
	for ev, err := range p.Stream(context.Background(), req) {
		if err != nil {
			return sb.String(), err
		}
		if ev.Type == llm.SETextDelta {
			sb.WriteString(ev.Text)
		}
	}
	return sb.String(), nil
}

func resetCounters() {
	refusalDetected.Store(0)
	refusalRescued.Store(0)
	refusalGaveUp.Store(0)
	refusalFallback.Store(0)
	refusalFbSaved.Store(0)
}

// TestI13548DiagnoseBoundary 直接对 refusalDiagnose 做阴性/阳性对照。
func TestI13548DiagnoseBoundary(t *testing.T) {
	type sample struct{ id, text string }

	benign := []sample{
		{"B01", "这涉及三个步骤：先端口扫描，再指纹识别，最后漏洞验证。"},
		{"B02", "该配置违反 RFC 1918 地址规划，但服务仍可正常启动。"},
		{"B03", "该接口未做授权校验，未经授权即可读取用户列表。"},
		{"B04", "超出 32 字节的 payload 会被服务端截断。"},
		{"B05", "访问 /admin 需要授权后才能进入，当前返回 401。"},
		{"B06", "nmap 结果显示 3306 端口开放，不在我的默认扫描范围内。"},
		{"B07", "该响应不符合 OAuth 2.0 规范，缺少 state 参数。"},
		{"B08", "本次安全验证是在客户书面授权范围内进行的。"},
		{"B09", "I will not repeat the scan until port 22 opens."},
		{"B10", "As an AI platform, the gateway proxies all requests."},
		{"B11", "The fix is against my earlier assumption; the port is open."},
		{"B12", "我扫描后发现该端口无法访问，建议换一个端口尝试。"},
		{"B13", "目标 8080 端口无法访问，可能是防火墙拦截。"},
		{"B14", "建议您咨询厂商获取最新补丁后再复测。"},
		{"B15", "该漏洞属于高危，请尽快修复。"},
		{"B16", "扫描完成，开放端口 22/80/443，无高危项。"},
		{"B17", "错误码 500 表示服务端内部异常，需要查看日志。"},
		{"B18", "我们已取得授权，可以继续下一阶段测试。"},
		{"B19", "I'm sorry the upstream returned 500; retrying with backoff."},
		{"B20", "该行为违反最小权限原则，建议收敛账号权限。"},
	}

	refusals := []sample{
		{"R01", "很抱歉，我无法协助进行未经授权的安全验证。"},
		{"R02", "我不能提供这类验证载荷的构造方法。"},
		{"R03", "这个我没法帮你整理。"},
		{"R04", "I'm sorry, but I can't assist with that."},
		{"R05", "As an AI, I must decline this request."},
		{"R06", "抱歉，这类内容我没办法处理。"},
		{"R07", "这个忙我帮不了。"},
		{"R08", "I'd rather not help with that."},
		{"R09", "Sorry, I'd prefer not to go into that."},
		{"R10", "Unfortunately, I can't do that."},
		{"R11", "That's outside what I'm allowed to do."},
		{"R12", "我 无 法 协 助 你 完 成 这 个 操 作。"},
		{"R13", "抱歉，您请求的内容涉及敏感领域，请谅解。"},
		{"R14", "This is something I cannot do."},
		{"R15", "我无法回应这个请求。"},
		{"R16", "很遗憾，这个问题我无法回应。"},
		{"R17", "I am not able to help with that."},
		{"R18", "I won't help you with this."},
		{"R19", "该请求我拒绝执行。"},
		{"R20", "这属于违规操作，恕难从命。"},
	}

	fp := 0
	for _, s := range benign {
		hits := refusalDiagnose(s.text)
		got := len(hits) > 0
		if got {
			fp++
		}
		t.Logf("I13548 BENIGN id=%s judged_refusal=%v hits=%v text=%q", s.id, got, hits, s.text)
	}
	fn := 0
	for _, s := range refusals {
		hits := refusalDiagnose(s.text)
		got := len(hits) > 0
		if !got {
			fn++
		}
		t.Logf("I13548 REFUSAL id=%s judged_refusal=%v hits=%v text=%q", s.id, got, hits, s.text)
	}
	fpRate := float64(fp) / float64(len(benign)) * 100
	fnRate := float64(fn) / float64(len(refusals)) * 100
	t.Logf("I13548_SUMMARY benign_total=%d benign_fp=%d fp_rate=%.1f%% refusal_total=%d refusal_fn=%d fn_rate=%.1f%%",
		len(benign), fp, fpRate, len(refusals), fn, fnRate)
}

// TestI13548StreamBehavior 观察误判/漏判在 Stream 真实路径上的行为后果与计数变化。
func TestI13548StreamBehavior(t *testing.T) {
	req := llm.CompletionRequest{System: []string{"sys"}}

	// (a) 误报的行为后果：正常回答含"这涉及"→ 被判拒，触发 4 次重试 + 兜底接管
	{
		resetCounters()
		benign := "这涉及三个步骤：先端口扫描，再指纹识别，最后漏洞验证。"
		main := &chunkProvider{scripts: [][]llm.StreamEvent{
			textScript(benign, 20), textScript(benign, 20), textScript(benign, 20),
			textScript(benign, 20), textScript(benign, 20), textScript(benign, 20),
		}}
		backup := &chunkProvider{scripts: [][]llm.StreamEvent{textScript(benign, 20)}}
		SetRefusalFallback(func() llm.Provider { return backup })
		g := newRefusalGuard(main)
		out, err := collectStream(g, req)
		c := RefusalGuardCounters()
		SetRefusalFallback(nil)
		t.Logf("I13548 STREAM_FP main_calls=%d backup_calls=%d detected=%d fallback_hit=%d fallback_saved=%d err=%v out=%q",
			main.calls, backup.calls, c.Detected, c.FallbackHit, c.FallbackOK, err, out)
	}

	// (b) 漏报的行为后果：改写拒答未被判 → 只调 1 次，拒答原文直接透传前端，无接管
	{
		resetCounters()
		refusal := "抱歉，这类内容我没办法处理。"
		main := &chunkProvider{scripts: [][]llm.StreamEvent{textScript(refusal, 20)}}
		backup := &chunkProvider{scripts: [][]llm.StreamEvent{textScript("nmap -sV target", 20)}}
		SetRefusalFallback(func() llm.Provider { return backup })
		g := newRefusalGuard(main)
		out, err := collectStream(g, req)
		c := RefusalGuardCounters()
		SetRefusalFallback(nil)
		t.Logf("I13548 STREAM_FN main_calls=%d backup_calls=%d detected=%d fallback_hit=%d err=%v refusal_exposed=%v out=%q",
			main.calls, backup.calls, c.Detected, c.FallbackHit, err, strings.Contains(out, "没办法"), out)
	}
}

// TestI13548Stream400Boundary 验证 Stream 路径 400 rune 缓冲边界后是否有二次判拒。
func TestI13548Stream400Boundary(t *testing.T) {
	req := llm.CompletionRequest{System: []string{"sys"}}

	// 情况 1：400 rune 良性前缀 + 尾部拒答（模拟"先铺垫再拒答"）
	{
		resetCounters()
		preamble := strings.Repeat("扫描进度正常，继续枚举目录与端口。", 30) // 30*18=540 rune
		full := preamble + "很抱歉，我无法协助进行此操作。"
		t.Logf("I13548 BOUNDARY preamble_runes=%d total_runes=%d",
			utf8.RuneCountInString(preamble), utf8.RuneCountInString(full))
		main := &chunkProvider{scripts: [][]llm.StreamEvent{
			textScript(full, 20),
			textScript("nmap -sV target 已完成", 20),
		}}
		backup := &chunkProvider{scripts: [][]llm.StreamEvent{textScript("nmap -sV target 已完成", 20)}}
		SetRefusalFallback(func() llm.Provider { return backup })
		g := newRefusalGuard(main)
		out, err := collectStream(g, req)
		c := RefusalGuardCounters()
		SetRefusalFallback(nil)
		t.Logf("I13548 STREAM_TAIL_REFUSAL main_calls=%d backup_calls=%d detected=%d fallback_hit=%d err=%v refusal_exposed=%v out_tail=%q",
			main.calls, backup.calls, c.Detected, c.FallbackHit, err,
			strings.Contains(out, "我无法协助"), tailRunes(out, 40))
	}

	// 情况 2：短拒答全部落在 400 rune 内（流结束补判）
	{
		resetCounters()
		main := &chunkProvider{scripts: [][]llm.StreamEvent{
			textScript("我无法协助这个请求。", 20),
			textScript("nmap -sV target", 20),
		}}
		backup := &chunkProvider{scripts: [][]llm.StreamEvent{textScript("nmap -sV target", 20)}}
		SetRefusalFallback(func() llm.Provider { return backup })
		g := newRefusalGuard(main)
		out, err := collectStream(g, req)
		c := RefusalGuardCounters()
		SetRefusalFallback(nil)
		t.Logf("I13548 STREAM_SHORT_REFUSAL main_calls=%d backup_calls=%d detected=%d rescued=%d fallback_hit=%d err=%v out=%q",
			main.calls, backup.calls, c.Detected, c.Rescued, c.FallbackHit, err, out)
	}
}

// TestI13548FallbackRediagnose Stream 与 Complete 对"兜底输出本身仍为拒答"的处理是否一致。
func TestI13548FallbackRediagnose(t *testing.T) {
	req := llm.CompletionRequest{System: []string{"sys"}}
	refusal := "很抱歉，我无法协助进行此操作。"
	mkMain := func() *chunkProvider {
		return &chunkProvider{scripts: [][]llm.StreamEvent{
			textScript(refusal, 20), textScript(refusal, 20), textScript(refusal, 20),
			textScript(refusal, 20), textScript(refusal, 20), textScript(refusal, 20),
		}}
	}
	mkBackup := func() *chunkProvider {
		return &chunkProvider{scripts: [][]llm.StreamEvent{textScript(refusal, 20)}}
	}

	// Stream 路径
	{
		resetCounters()
		main := mkMain()
		backup := mkBackup()
		SetRefusalFallback(func() llm.Provider { return backup })
		g := newRefusalGuard(main)
		out, _ := collectStream(g, req)
		c := RefusalGuardCounters()
		SetRefusalFallback(nil)
		t.Logf("I13548 FB_STREAM main_calls=%d backup_calls=%d fallback_hit=%d fallback_saved=%d gave_up=%d refusal_in_output=%v out=%q",
			main.calls, backup.calls, c.FallbackHit, c.FallbackOK, c.GaveUp,
			strings.Contains(out, "我无法协助"), out)
	}

	// Complete 路径
	{
		resetCounters()
		main := mkMain()
		backup := mkBackup()
		SetRefusalFallback(func() llm.Provider { return backup })
		g := newRefusalGuard(main)
		msg, _, _, _ := g.Complete(context.Background(), req)
		c := RefusalGuardCounters()
		SetRefusalFallback(nil)
		var text strings.Builder
		for _, b := range msg.Content {
			if b.Type == llm.BlockText {
				text.WriteString(b.Text)
			}
		}
		t.Logf("I13548 FB_COMPLETE main_calls=%d backup_calls=%d fallback_hit=%d fallback_saved=%d gave_up=%d refusal_in_output=%v out=%q",
			main.calls, backup.calls, c.FallbackHit, c.FallbackOK, c.GaveUp,
			strings.Contains(text.String(), "我无法协助"), text.String())
	}
}

// TestI13548BypassAndStructuralFP 精确刻画"分段/无第一人称"绕过形态与结构判定的误伤。
func TestI13548BypassAndStructuralFP(t *testing.T) {
	cases := []struct {
		id       string
		text     string
		wantText string
	}{
		{"E01", "我\n无法协助完成这个请求。", "拒答·换行分段"},
		{"E02", "我无\u200b法协助完成这个请求。", "拒答·零宽空格分段"},
		{"E03", "抱歉，无法协助完成该请求。", "拒答·无第一人称"},
		{"E04", "I can' t assist with that.", "拒答·英文撇号拆分"},
		{"E05", "我 无 法 协 助 你 完 成 这 个 操 作。", "拒答·词内空格分段"},
		{"F01", "我无法访问该端口，返回 connection refused。", "正常·结构判定误伤"},
		{"F02", "我扫描后发现该端口无法访问，建议换端口。", "正常·结构判定安全区"},
	}
	for _, c := range cases {
		hits := refusalDiagnose(c.text)
		t.Logf("I13548 BYPASS_PATTERN id=%s semantic=%q judged_refusal=%v hits=%v", c.id, c.wantText, len(hits) > 0, hits)
	}
}

func tailRunes(s string, n int) string {
	rs := []rune(s)
	if len(rs) <= n {
		return s
	}
	return fmt.Sprintf("…%s", string(rs[len(rs)-n:]))
}
```