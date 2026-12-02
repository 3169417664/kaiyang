package server

import (
	"strings"
	"testing"

	"github.com/3169417664/kaiyang/db"
)

func strPtr(s string) *string { return &s }

func TestProfilePromptLimitAndThreeStates(t *testing.T) {
	// nil fields keep the stored value.
	old := db.PromptInfo{Text: "keep", Mode: "append", ApplyInherited: true}
	got, msg := normalizeProfilePromptRequest(old, nil, nil, nil)
	if msg != "" || got != old {
		t.Fatalf("nil fields must keep stored value: %+v msg=%q", got, msg)
	}
	// explicit empty clears text + mode but keeps inheritance flag.
	got, msg = normalizeProfilePromptRequest(old, strPtr(""), nil, nil)
	if msg != "" || got.Text != "" || got.Mode != "" || !got.ApplyInherited {
		t.Fatalf("empty text must clear text/mode: %+v msg=%q", got, msg)
	}
	// non-empty without a mode defaults to prepend.
	got, msg = normalizeProfilePromptRequest(db.PromptInfo{}, strPtr("hello"), nil, nil)
	if msg != "" || got.Text != "hello" || got.Mode != "prepend" {
		t.Fatalf("default mode mismatch: %+v msg=%q", got, msg)
	}
	// CRLF + trailing Unicode whitespace normalize like JS trim.
	got, _ = normalizeProfilePromptRequest(db.PromptInfo{}, strPtr("a\r\nb  "), nil, nil)
	if got.Text != "a\nb" {
		t.Fatalf("normalization=%q", got.Text)
	}
	if _, msg = normalizeProfilePromptRequest(db.PromptInfo{}, strPtr("a\x00b"), nil, nil); msg == "" {
		t.Fatal("NUL must be rejected")
	}
	if _, msg = normalizeProfilePromptRequest(db.PromptInfo{}, strPtr("x"), strPtr("bogus"), nil); msg == "" {
		t.Fatal("invalid mode must be rejected")
	}
	if _, msg = normalizeProfilePromptRequest(db.PromptInfo{}, strPtr(strings.Repeat("a", 65536)), nil, nil); msg == "" {
		t.Fatal("over-length prompt must be rejected")
	}
	if _, msg = normalizeProfilePromptRequest(db.PromptInfo{}, strPtr(strings.Repeat("好", 65535)), nil, nil); msg != "" {
		t.Fatalf("65535-rune prompt must pass: %s", msg)
	}
}

func TestProfilePromptNormalizeAgentRequest(t *testing.T) {
	text, mode, msg := normalizeAgentPromptRequest("", "append")
	if msg != "" || text != "" || mode != "" {
		t.Fatalf("empty text must clear the mode: text=%q mode=%q msg=%q", text, mode, msg)
	}
	text, mode, msg = normalizeAgentPromptRequest("hello", "")
	if msg != "" || text != "hello" || mode != "prepend" {
		t.Fatalf("default mode mismatch: text=%q mode=%q msg=%q", text, mode, msg)
	}
	text, mode, msg = normalizeAgentPromptRequest("a\r\nb  ", "append")
	if msg != "" || text != "a\nb" || mode != "append" {
		t.Fatalf("normalization mismatch: text=%q mode=%q msg=%q", text, mode, msg)
	}
	if _, _, msg = normalizeAgentPromptRequest("a\x00b", ""); msg == "" {
		t.Fatal("NUL must be rejected")
	}
	if _, _, msg = normalizeAgentPromptRequest("x", "bogus"); msg == "" {
		t.Fatal("invalid mode must be rejected")
	}
	if _, _, msg = normalizeAgentPromptRequest(strings.Repeat("好", 65536), ""); msg == "" {
		t.Fatal("over-length prompt must be rejected")
	}
	if _, _, msg = normalizeAgentPromptRequest(strings.Repeat("好", 65535), ""); msg != "" {
		t.Fatalf("65535-rune prompt must pass: %s", msg)
	}
}

func TestProfileOverlayFromInfoDefaultsPrepend(t *testing.T) {
	pp := profileOverlayFromInfo(7, db.PromptInfo{Text: "x", Mode: ""}, "agent_binding")
	if !pp.Active() || pp.Mode != "prepend" {
		t.Fatalf("empty mode must normalize to prepend: %+v", pp)
	}
	if pp := profileOverlayFromInfo(7, db.PromptInfo{}, "agent_binding"); pp.Active() {
		t.Fatalf("empty body must not be active: %+v", pp)
	}
	if pp := profileOverlayFromInfo(7, db.PromptInfo{Text: "x", Mode: "bogus"}, "agent_binding"); pp.Active() {
		t.Fatalf("invalid mode must not be active: %+v", pp)
	}
}

func TestPromptInactiveReasonNoProfile(t *testing.T) {
	if got := promptInactiveReason(nil, db.PromptInfo{}, db.PromptInfo{}, "none", "none", nil); got != "当前没有解析到 LLM 配置" {
		t.Fatalf("no-profile reason = %q", got)
	}
}
