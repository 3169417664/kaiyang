package agent

// Retry-After hint plumbing.
//
// The LLM SDK (norma) retries transient HTTP failures internally and only gives
// the caller an error string; the response headers are gone by then. KAIYANG
// wraps the SDK's HTTP client with quotaAwareTransport, which still sees the raw
// response. This small context value carries the last Retry-After from that
// transport up to the outer same-provider retry loop in server/task_llm.go.
//
// It is intentionally a mutable pointer stored on the context: the transport
// writes it while handling a response, and the retry loop reads-and-clears it
// before sleeping. Without this, a gateway that says "retry after 30s" is
// retried after the SDK's 0.5-8s ladder, which usually just burns quota.

import (
	"context"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"
)

// RetryAfterHint is a concurrency-safe one-slot holder for a Retry-After delay.
// A zero value is ready to use.
type RetryAfterHint struct {
	mu sync.Mutex
	d  time.Duration
}

type retryAfterHintKey struct{}

// WithRetryAfterHint returns a child context carrying a fresh hint holder.
func WithRetryAfterHint(ctx context.Context) (context.Context, *RetryAfterHint) {
	h := &RetryAfterHint{}
	return context.WithValue(ctx, retryAfterHintKey{}, h), h
}

// retryAfterHintFromContext returns the holder, or nil when absent.
func retryAfterHintFromContext(ctx context.Context) *RetryAfterHint {
	h, _ := ctx.Value(retryAfterHintKey{}).(*RetryAfterHint)
	return h
}

// Set records a Retry-After delay. Negative values are clamped to zero.
func (h *RetryAfterHint) Set(d time.Duration) {
	if h == nil {
		return
	}
	if d < 0 {
		d = 0
	}
	h.mu.Lock()
	h.d = d
	h.mu.Unlock()
}

// Take returns the recorded delay and clears it, so a stale header from an
// earlier attempt cannot affect a later retry.
func (h *RetryAfterHint) Take() time.Duration {
	if h == nil {
		return 0
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	d := h.d
	h.d = 0
	return d
}

// parseRetryAfterHeader accepts both delta-seconds and HTTP-date forms.
func parseRetryAfterHeader(v string) (time.Duration, bool) {
	v = strings.TrimSpace(v)
	if v == "" {
		return 0, false
	}
	if secs, err := strconv.Atoi(v); err == nil && secs >= 0 {
		return time.Duration(secs) * time.Second, true
	}
	if t, err := http.ParseTime(v); err == nil {
		d := time.Until(t)
		if d < 0 {
			d = 0
		}
		return d, true
	}
	return 0, false
}
