package db

import (
	"testing"
	"time"
)

// pendingScopeTaskID 用时间戳派生一个隔离 task_id（pending_scope 无外键）。
func pendingScopeTaskID() int64 { return time.Now().UnixNano() & 0x7fffffffffff }

func TestPendingScopeUpsertIdempotent(t *testing.T) {
	d, as, _ := testSetup(t)
	defer d.Close()
	taskID := pendingScopeTaskID()
	t.Cleanup(func() { d.Exec(`DELETE FROM pending_scope WHERE task_id=$1`, taskID) })

	created, err := as.UpsertPendingScope(taskID, "cidr", "10.0.3.0/24")
	if err != nil {
		t.Fatal(err)
	}
	if !created {
		t.Fatal("首次登记应返回 created=true")
	}
	created, err = as.UpsertPendingScope(taskID, "cidr", "10.0.3.0/24")
	if err != nil {
		t.Fatal(err)
	}
	if created {
		t.Fatal("重复登记应返回 created=false")
	}
	p, err := as.GetPendingScopeByValue(taskID, "cidr", "10.0.3.0/24")
	if err != nil {
		t.Fatal(err)
	}
	if p.Hits != 2 {
		t.Fatalf("hits=%d, want 2", p.Hits)
	}
	if p.Status != "pending" {
		t.Fatalf("status=%q, want pending", p.Status)
	}
}

func TestPendingScopeDecideStopsHitAccumulation(t *testing.T) {
	d, as, _ := testSetup(t)
	defer d.Close()
	taskID := pendingScopeTaskID()
	t.Cleanup(func() { d.Exec(`DELETE FROM pending_scope WHERE task_id=$1`, taskID) })

	if _, err := as.UpsertPendingScope(taskID, "cidr", "10.0.4.0/24"); err != nil {
		t.Fatal(err)
	}
	p, err := as.GetPendingScopeByValue(taskID, "cidr", "10.0.4.0/24")
	if err != nil {
		t.Fatal(err)
	}
	decided, err := as.DecidePendingScope(p.ID, true)
	if err != nil {
		t.Fatal(err)
	}
	if decided.Status != "approved" || decided.DecidedAt == nil {
		t.Fatalf("approve 后 status=%q decided_at=%v", decided.Status, decided.DecidedAt)
	}
	// 已处置条目不再累计 hits。
	if _, err := as.UpsertPendingScope(taskID, "cidr", "10.0.4.0/24"); err != nil {
		t.Fatal(err)
	}
	after, err := as.GetPendingScope(p.ID)
	if err != nil {
		t.Fatal(err)
	}
	if after.Hits != decided.Hits {
		t.Fatalf("已决条目 hits 仍增长: %d -> %d", decided.Hits, after.Hits)
	}
	// 重复同一决定不改变状态。
	again, err := as.DecidePendingScope(p.ID, true)
	if err != nil {
		t.Fatal(err)
	}
	if again.Status != "approved" {
		t.Fatalf("重复 approve 后 status=%q", again.Status)
	}
}

func TestListPendingScopeFiltersDecided(t *testing.T) {
	d, as, _ := testSetup(t)
	defer d.Close()
	taskID := pendingScopeTaskID()
	t.Cleanup(func() { d.Exec(`DELETE FROM pending_scope WHERE task_id=$1`, taskID) })

	if _, err := as.UpsertPendingScope(taskID, "cidr", "10.0.5.0/24"); err != nil {
		t.Fatal(err)
	}
	if _, err := as.UpsertPendingScope(taskID, "cidr", "10.0.6.0/24"); err != nil {
		t.Fatal(err)
	}
	p, err := as.GetPendingScopeByValue(taskID, "cidr", "10.0.6.0/24")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := as.DecidePendingScope(p.ID, false); err != nil {
		t.Fatal(err)
	}
	pending, err := as.ListPendingScope(taskID, false)
	if err != nil {
		t.Fatal(err)
	}
	if len(pending) != 1 || pending[0].Value != "10.0.5.0/24" {
		t.Fatalf("pending 列表异常: %+v", pending)
	}
	all, err := as.ListPendingScope(taskID, true)
	if err != nil {
		t.Fatal(err)
	}
	if len(all) != 2 {
		t.Fatalf("all 列表应含已决条目, got %d", len(all))
	}
}
