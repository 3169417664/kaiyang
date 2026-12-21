package server

import (
	"context"
	"testing"
)

// newTestServer builds a Server and registers Close with the test cleanup stack.
func newTestServer(t *testing.T, ctx context.Context, m *Manager, skillDir, dataDir, keyDir string) *Server {
	t.Helper()
	s := New(ctx, m, skillDir, dataDir, keyDir)
	t.Cleanup(s.Close)
	return s
}
