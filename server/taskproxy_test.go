package server

import (
	"encoding/json"
	"testing"

	"github.com/3169417664/kaiyang/db"
	"github.com/3169417664/kaiyang/tunnel"
)

func rec(id int64, kind, adapter, state string, socks int, user, pass string) *db.TunnelRecord {
	p, _ := json.Marshal(tunnel.Plan{Kind: kind, Adapter: adapter, SocksPort: socks, AuthUser: user, AuthPass: pass})
	return &db.TunnelRecord{ID: id, Kind: kind, Adapter: adapter, State: state, DeployParams: p}
}

func TestPickUpstreamPrefersLatestAliveSocks(t *testing.T) {
	recs := []*db.TunnelRecord{
		rec(1, tunnel.KindSocks, tunnel.AdapterChisel, db.TunnelAlive, 20101, "", ""),
		rec(2, tunnel.KindSocks, tunnel.AdapterSuo5, db.TunnelAlive, 20102, "u", "p"),
		rec(3, tunnel.KindPortfwd, tunnel.AdapterChisel, db.TunnelAlive, 20103, "", ""),
		rec(4, tunnel.KindSocks, tunnel.AdapterChisel, db.TunnelError, 20104, "", ""),
	}
	got := pickUpstream(recs, "http://global:8080")
	if want := "socks5://u:p@127.0.0.1:20102"; got != want {
		t.Fatalf("got %q want %q", got, want)
	}
}

func TestPickUpstreamFallsBackGlobal(t *testing.T) {
	if got := pickUpstream(nil, "http://global:8080"); got != "http://global:8080" {
		t.Fatalf("got %q", got)
	}
	if got := pickUpstream([]*db.TunnelRecord{rec(1, tunnel.KindSocks, tunnel.AdapterChisel, db.TunnelError, 1, "", "")}, ""); got != "" {
		t.Fatalf("got %q", got)
	}
}

func TestParseTaskProxyPortRange(t *testing.T) {
	min, max := parseTaskProxyPortRange("")
	if min != 21100 || max != 21199 {
		t.Fatalf("default pool = %d-%d", min, max)
	}
	min, max = parseTaskProxyPortRange("30000-30010")
	if min != 30000 || max != 30010 {
		t.Fatalf("custom pool = %d-%d", min, max)
	}
	min, max = parseTaskProxyPortRange("bad")
	if min != 21100 || max != 21199 {
		t.Fatalf("invalid pool should fall back, got %d-%d", min, max)
	}
}
