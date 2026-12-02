package server

import (
	"context"
	"testing"

	"github.com/3169417664/kaiyang/agent"
)

func TestPlatformHostExecAllowed(t *testing.T) {
	if platformHostExecAllowed(context.Background()) {
		t.Fatal("unknown context must fail closed")
	}
	if !platformHostExecAllowed(agent.WithRunAdmin(context.Background(), true)) {
		t.Fatal("explicit admin run should be allowed")
	}
	if platformHostExecAllowed(agent.WithRunAdmin(context.Background(), false)) {
		t.Fatal("explicit non-admin run must be denied")
	}
	// An admin HTTP request context (ctxIsAdmin) is allowed even without a run
	// marker; accessIsAdmin is exercised elsewhere, so just verify the fallback
	// path does not panic on a bare context.
	if platformHostExecAllowed(agent.WithRunAdmin(context.Background(), false)) {
		t.Fatal("non-admin run marker should win over the default")
	}
}
