package agent

import (
	"context"
	"errors"
	"iter"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/3169417664/kaiyang/db"
	"github.com/Autumn-27/norma/llm"
)

// 截断（stop=max_tokens/length）导致空正文时，必须按预算阶梯升档重试，
// 而不是原样重试同一预算。
func TestCompressEscalatesOnTruncatedEmpty(t *testing.T) {
	prov := &fakeProvider{
		reply: func(call, _ int, _ string) string {
			if call < 2 {
				return ""
			}
			return "摘要正文"
		},
		stop: func(call int) string {
			if call < 2 {
				return "length"
			}
			return ""
		},
	}
	c := NewCompactor(prov, "test-model")
	body, err := c.compress(context.Background(), &coldGraph{}, block{Members: []int64{1}}, map[int64]*db.Node{})
	if err != nil {
		t.Fatalf("升档后应成功: %v", err)
	}
	if body != "摘要正文" {
		t.Errorf("正文不对: %q", body)
	}
	calls := prov.snapshotCalls()
	if len(calls) != 3 {
		t.Fatalf("应调用 3 次（三档），实际 %d", len(calls))
	}
	want := []int{65536, 131072, 262144}
	for i, w := range want {
		if calls[i].MaxTokens != w {
			t.Errorf("第 %d 档预算=%d，应为 %d", i+1, calls[i].MaxTokens, w)
		}
	}
}

// 正常 stop 但空正文：norma 已在同预算内重试过，不应盲目升预算。
func TestCompressDoesNotEscalateOnNormalEmpty(t *testing.T) {
	prov := &fakeProvider{
		reply: func(int, int, string) string { return "" },
		stop:  func(int) string { return "stop" },
	}
	c := NewCompactor(prov, "test-model")
	_, err := c.compress(context.Background(), &coldGraph{}, block{Members: []int64{1}}, map[int64]*db.Node{})
	if err == nil {
		t.Fatal("空正文应报错")
	}
	if prov.callCount() != 1 {
		t.Errorf("正常 stop 的空正文不应升档，实际调用 %d 次", prov.callCount())
	}
	if !strings.Contains(err.Error(), "empty body") {
		t.Errorf("错误信息缺少 empty body: %v", err)
	}
}

// 非空但被截断：不能当成功写半截摘要，应升档重试；第三档成功则用新正文。
func TestCompressEscalatesTruncatedPartial(t *testing.T) {
	prov := &fakeProvider{
		reply: func(call, _ int, _ string) string {
			if call == 0 {
				return "半截"
			}
			return "完整摘要"
		},
		stop: func(call int) string {
			if call == 0 {
				return "max_tokens"
			}
			return "stop"
		},
	}
	c := NewCompactor(prov, "test-model")
	body, err := c.compress(context.Background(), &coldGraph{}, block{Members: []int64{1}}, map[int64]*db.Node{})
	if err != nil {
		t.Fatalf("升档后应成功: %v", err)
	}
	if body != "完整摘要" {
		t.Errorf("应返回升档后的完整正文，得到 %q", body)
	}
	if prov.callCount() != 2 {
		t.Errorf("应调用 2 次，实际 %d", prov.callCount())
	}
}

// 三档都被截断时返回最长的一段，避免整块工作白费；绝不静默接受第一段半截。
func TestCompressKeepsLongestPartialWhenAllTruncated(t *testing.T) {
	prov := &fakeProvider{
		reply: func(call, _ int, _ string) string { return strings.Repeat("x", 10*(call+1)) },
		stop:  func(int) string { return "length" },
	}
	c := NewCompactor(prov, "test-model")
	body, err := c.compress(context.Background(), &coldGraph{}, block{Members: []int64{1}}, map[int64]*db.Node{})
	if err != nil {
		t.Fatalf("应保留最长正文而非报错: %v", err)
	}
	if len(body) != 30 {
		t.Errorf("应保留最长正文（30 bytes），得到 %d", len(body))
	}
	if prov.callCount() != 3 {
		t.Errorf("应跑满三档，实际 %d 次", prov.callCount())
	}
}

// blockingProvider 第一次调用卡到 ctx 超时，第二次正常返回，用于验证
// 「单次超时 → 升预算重试」。
type blockingProvider struct {
	mu      sync.Mutex
	calls   int
	failErr error // 非 nil 时每次都直接返回该错误
}

func (p *blockingProvider) Stream(context.Context, llm.CompletionRequest) iter.Seq2[llm.StreamEvent, error] {
	return func(func(llm.StreamEvent, error) bool) {}
}

func (p *blockingProvider) Complete(ctx context.Context, _ llm.CompletionRequest) (llm.Message, string, llm.Usage, error) {
	p.mu.Lock()
	n := p.calls
	p.calls++
	p.mu.Unlock()
	if p.failErr != nil {
		return llm.Message{}, "", llm.Usage{}, p.failErr
	}
	if n == 0 {
		<-ctx.Done()
		return llm.Message{}, "", llm.Usage{}, ctx.Err()
	}
	return llm.Message{Content: []llm.ContentBlock{llm.TextBlock("ok")}}, "stop", llm.Usage{}, nil
}

func (p *blockingProvider) callCount() int {
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.calls
}

func TestCompressRetriesPerAttemptTimeout(t *testing.T) {
	prov := &blockingProvider{}
	c := NewCompactor(prov, "test-model")
	c.SetBlockTimeout(30*time.Millisecond, 30*time.Millisecond)
	body, err := c.compress(context.Background(), &coldGraph{}, block{Members: []int64{1}}, map[int64]*db.Node{})
	if err != nil {
		t.Fatalf("单次超时应重试并成功: %v", err)
	}
	if body != "ok" {
		t.Errorf("正文不对: %q", body)
	}
	if prov.callCount() != 2 {
		t.Errorf("应重试一次（共 2 次），实际 %d", prov.callCount())
	}
}

// 非超时错误（400/401 等）立即上抛，不浪费配额升档。
func TestCompressDoesNotRetryNonTimeoutError(t *testing.T) {
	want := errors.New("400 bad request")
	prov := &blockingProvider{failErr: want}
	c := NewCompactor(prov, "test-model")
	_, err := c.compress(context.Background(), &coldGraph{}, block{Members: []int64{1}}, map[int64]*db.Node{})
	if !errors.Is(err, want) {
		t.Fatalf("应原样返回非超时错误，得到 %v", err)
	}
	if prov.callCount() != 1 {
		t.Errorf("非超时错误不应重试，实际 %d 次", prov.callCount())
	}
}

// 父批次 ctx 已取消时不再升档重试。
func TestCompressDoesNotRetryAfterBatchCanceled(t *testing.T) {
	prov := &blockingProvider{}
	c := NewCompactor(prov, "test-model")
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	_, err := c.compress(ctx, &coldGraph{}, block{Members: []int64{1}}, map[int64]*db.Node{})
	if err == nil {
		t.Fatal("父 ctx 已取消应返回错误")
	}
	if prov.callCount() != 0 {
		t.Errorf("父 ctx 已取消不应发起调用，实际 %d 次", prov.callCount())
	}
}

// 预算阶梯必须严格递增；配置倒挂时按首档翻倍兜底。
func TestCompactionBudgetLadderIsStrictlyIncreasing(t *testing.T) {
	c := NewCompactor(&fakeProvider{}, "m")
	c.SetOutputTokens(70000)
	c.SetRetryBudgets(1000, 2000) // 都低于首档
	got := c.budgetLadder()
	for i := 1; i < len(got); i++ {
		if got[i] <= got[i-1] {
			t.Fatalf("预算阶梯未严格递增: %v", got)
		}
	}
	if got[0] != 70000 {
		t.Errorf("首档应为配置值 70000，得到 %d", got[0])
	}
}
