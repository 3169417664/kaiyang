package agent

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestParseRetryAfterHeader(t *testing.T) {
	if d, ok := parseRetryAfterHeader("7"); !ok || d != 7*time.Second {
		t.Fatalf("delta-seconds: got %v/%v", d, ok)
	}
	if d, ok := parseRetryAfterHeader("0"); !ok || d != 0 {
		t.Fatalf("zero: got %v/%v", d, ok)
	}
	if _, ok := parseRetryAfterHeader("not-a-date"); ok {
		t.Fatal("garbage should not parse")
	}
	// HTTP-date in the past clamps to zero rather than going negative.
	past := time.Now().Add(-time.Hour).UTC().Format(http.TimeFormat)
	if d, ok := parseRetryAfterHeader(past); !ok || d != 0 {
		t.Fatalf("past date: got %v/%v", d, ok)
	}
}

func TestRetryAfterHintSetTake(t *testing.T) {
	var nilHint *RetryAfterHint
	nilHint.Set(time.Second) // must not panic
	if d := nilHint.Take(); d != 0 {
		t.Fatalf("nil hint Take=%v", d)
	}
	_, h := WithRetryAfterHint(context.Background())
	h.Set(3 * time.Second)
	if d := h.Take(); d != 3*time.Second {
		t.Fatalf("Take=%v, want 3s", d)
	}
	if d := h.Take(); d != 0 {
		t.Fatalf("second Take=%v, want 0 (cleared)", d)
	}
	h.Set(-time.Second)
	if d := h.Take(); d != 0 {
		t.Fatalf("negative Set should clamp to 0, got %v", d)
	}
}

// The transport must (a) append application/json to a streaming Accept and
// (b) surface Retry-After to the retry loop via the context hint.
func TestQuotaAwareTransportAddsAcceptAndRetryAfter(t *testing.T) {
	var gotAccept string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotAccept = r.Header.Get("Accept")
		w.Header().Set("Retry-After", "7")
		w.WriteHeader(http.StatusTooManyRequests)
	}))
	defer srv.Close()

	ctx, hint := WithRetryAfterHint(context.Background())
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, srv.URL, strings.NewReader("{}"))
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("Accept", "text/event-stream")

	cl := &http.Client{Transport: quotaAwareTransport{base: http.DefaultTransport}}
	resp, err := cl.Do(req)
	if err != nil {
		t.Fatalf("request failed: %v", err)
	}
	resp.Body.Close()

	if gotAccept != "text/event-stream, application/json" {
		t.Errorf("Accept=%q, want text/event-stream, application/json", gotAccept)
	}
	if d := hint.Take(); d != 7*time.Second {
		t.Errorf("Retry-After hint=%v, want 7s", d)
	}
}

// Requests without an Accept header get application/json by default.
func TestQuotaAwareTransportDefaultsAcceptJSON(t *testing.T) {
	var gotAccept string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotAccept = r.Header.Get("Accept")
		w.WriteHeader(http.StatusOK)
	}))
	defer srv.Close()

	req, err := http.NewRequestWithContext(context.Background(), http.MethodPost, srv.URL, strings.NewReader("{}"))
	if err != nil {
		t.Fatal(err)
	}
	cl := &http.Client{Transport: quotaAwareTransport{base: http.DefaultTransport}}
	resp, err := cl.Do(req)
	if err != nil {
		t.Fatalf("request failed: %v", err)
	}
	resp.Body.Close()
	if gotAccept != "application/json" {
		t.Errorf("Accept=%q, want application/json", gotAccept)
	}
}
