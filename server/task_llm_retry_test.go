package server

import (
	"testing"
	"time"

	"github.com/3169417664/kaiyang/agent"
)

func inRange(d, lo, hi time.Duration) bool { return d >= lo && d <= hi }

func TestRetryBackoffWithHintPrefersRetryAfter(t *testing.T) {
	_, hint := agent.WithRetryAfterHint(t.Context())
	hint.Set(7 * time.Second)

	d := retryBackoffWithHint(time.Second, hint)
	if !inRange(d, 3500*time.Millisecond, 7*time.Second) {
		t.Fatalf("backoff=%v, want [3.5s,7s] (Retry-After with equal jitter)", d)
	}
	if hint.Take() != 0 {
		t.Fatal("hint should be consumed after one retry")
	}
}

func TestRetryBackoffWithHintClampsHugeRetryAfter(t *testing.T) {
	_, hint := agent.WithRetryAfterHint(t.Context())
	hint.Set(10 * time.Minute)

	d := retryBackoffWithHint(time.Second, hint)
	if !inRange(d, maxRetryAfter/2, maxRetryAfter) {
		t.Fatalf("backoff=%v, want clamped to [%v,%v]", d, maxRetryAfter/2, maxRetryAfter)
	}
}

func TestRetryBackoffWithHintUsesBaseWhenAbsent(t *testing.T) {
	_, hint := agent.WithRetryAfterHint(t.Context())
	d := retryBackoffWithHint(time.Second, hint)
	if !inRange(d, 500*time.Millisecond, time.Second) {
		t.Fatalf("backoff=%v, want [500ms,1s]", d)
	}
	if got := retryBackoffWithHint(0, hint); got != 0 {
		t.Fatalf("zero base should stay zero, got %v", got)
	}
	if got := retryBackoffWithHint(time.Second, nil); !inRange(got, 500*time.Millisecond, time.Second) {
		t.Fatalf("nil hint backoff=%v", got)
	}
}
