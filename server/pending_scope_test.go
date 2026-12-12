package server

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strconv"
	"testing"

	"github.com/3169417664/kaiyang/db"
)

func newScopeTestServer(t *testing.T) (*Server, *db.DB) {
	t.Helper()
	dsn, _, err := db.DSN()
	if err != nil || dsn == "" {
		t.Skip("no test database configured")
	}
	pg, err := db.Open(dsn)
	if err != nil {
		t.Skipf("postgres unavailable (%v) — skipping", err)
	}
	t.Cleanup(func() { _ = pg.Close() })
	s := &Server{m: &Manager{pg: pg, assets: pg.Assets(), tasks: map[string]*Task{}}}
	return s, pg
}

func newScopeTestTask(t *testing.T, pg *db.DB, label string) *db.Task {
	t.Helper()
	task, err := pg.CreateTaskWithOptions("scope-test-"+label, "scope test goal", db.TaskCreateOptions{})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_ = pg.DeleteTask(task.ID)
		_, _ = pg.Exec(`DELETE FROM pending_scope WHERE task_id=$1`, task.ID)
	})
	return task
}

func TestCSegment24(t *testing.T) {
	cases := map[string]string{
		"10.0.3.5":           "10.0.3.0/24",
		"10.0.3.255":         "10.0.3.0/24",
		"2001:db8:1:2::5":    "2001:db8:1:2::/48",
		"2001:db8:1:2::ffff": "2001:db8:1:2::/48",
		"not-an-ip":          "",
		"":                   "",
	}
	for in, want := range cases {
		if got := cSegment24(in); got != want {
			t.Fatalf("cSegment24(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestRegisterPendingScopeAggregates(t *testing.T) {
	s, pg := newScopeTestServer(t)
	task := newScopeTestTask(t, pg, "aggregate")
	if _, err := pg.Assets().AddAgentScope(task.ID, "ip", "10.0.0.1", "test", "manual"); err != nil {
		t.Fatal(err)
	}
	ips := []string{
		"10.0.0.1",        // 已在 scope 内，跳过
		"10.0.3.5",        // /24
		"10.0.3.9",        // 同段，只登记一次
		"10.0.4.1",        // 另一个 /24
		"2001:db8:1:2::5", // IPv6 /48
		"127.0.0.1",       // 本机回环，跳过
	}
	created, err := s.RegisterPendingScopeForIPs(task.ID, ips)
	if err != nil {
		t.Fatal(err)
	}
	if len(created) != 3 {
		t.Fatalf("created=%d, want 3: %+v", len(created), created)
	}
	got := map[string]bool{}
	for _, p := range created {
		got[p.Value] = true
	}
	for _, want := range []string{"10.0.3.0/24", "10.0.4.0/24", "2001:db8:1:2::/48"} {
		if !got[want] {
			t.Fatalf("缺少聚合网段 %s: %+v", want, created)
		}
	}
	// 重复侦察：不新增，只累 hits。
	created, err = s.RegisterPendingScopeForIPs(task.ID, ips)
	if err != nil {
		t.Fatal(err)
	}
	if len(created) != 0 {
		t.Fatalf("重复侦察不应新增: %+v", created)
	}
	rows, err := pg.Assets().ListPendingScope(task.ID, false)
	if err != nil {
		t.Fatal(err)
	}
	for _, p := range rows {
		if p.Hits != 2 {
			t.Fatalf("%s hits=%d, want 2", p.Value, p.Hits)
		}
	}
}

func TestPendingScopeDecideApproveWritesScope(t *testing.T) {
	s, pg := newScopeTestServer(t)
	task := newScopeTestTask(t, pg, "decide")
	if _, err := pg.Assets().UpsertPendingScope(task.ID, "cidr", "10.0.7.0/24"); err != nil {
		t.Fatal(err)
	}
	p, err := pg.Assets().GetPendingScopeByValue(task.ID, "cidr", "10.0.7.0/24")
	if err != nil {
		t.Fatal(err)
	}
	req := httptest.NewRequest(http.MethodPost, "/api/pending-scope/"+strconv.FormatInt(p.ID, 10)+"/decide",
		bytes.NewBufferString(`{"action":"approve"}`))
	req.SetPathValue("id", strconv.FormatInt(p.ID, 10))
	rec := httptest.NewRecorder()
	s.decidePendingScope(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("approve status=%d body=%s", rec.Code, rec.Body.String())
	}
	row, err := pg.Assets().GetPendingScope(p.ID)
	if err != nil {
		t.Fatal(err)
	}
	if row.Status != "approved" || row.DecidedAt == nil {
		t.Fatalf("approve 后 status=%q decided_at=%v", row.Status, row.DecidedAt)
	}
	scopes, err := pg.Assets().ListTaskScope(task.ID)
	if err != nil {
		t.Fatal(err)
	}
	found := false
	for _, sc := range scopes {
		if sc.Kind == "cidr" && sc.Net == "10.0.7.0/24" && sc.Source == "manual" {
			found = true
		}
	}
	if !found {
		t.Fatalf("approve 未写入 task_scope: %+v", scopes)
	}
	// 幂等：重复同一决定 200；冲突决定 409。
	req = httptest.NewRequest(http.MethodPost, "/api/pending-scope/1/decide", bytes.NewBufferString(`{"action":"approve"}`))
	req.SetPathValue("id", strconv.FormatInt(p.ID, 10))
	rec = httptest.NewRecorder()
	s.decidePendingScope(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("重复 approve status=%d", rec.Code)
	}
	req = httptest.NewRequest(http.MethodPost, "/api/pending-scope/1/decide", bytes.NewBufferString(`{"action":"dismiss"}`))
	req.SetPathValue("id", strconv.FormatInt(p.ID, 10))
	rec = httptest.NewRecorder()
	s.decidePendingScope(rec, req)
	if rec.Code != http.StatusConflict {
		t.Fatalf("冲突决定 status=%d, want 409", rec.Code)
	}
}

func TestPendingScopeDismissDoesNotWriteScope(t *testing.T) {
	s, pg := newScopeTestServer(t)
	task := newScopeTestTask(t, pg, "dismiss")
	if _, err := pg.Assets().UpsertPendingScope(task.ID, "cidr", "10.0.8.0/24"); err != nil {
		t.Fatal(err)
	}
	p, err := pg.Assets().GetPendingScopeByValue(task.ID, "cidr", "10.0.8.0/24")
	if err != nil {
		t.Fatal(err)
	}
	req := httptest.NewRequest(http.MethodPost, "/api/pending-scope/1/decide", bytes.NewBufferString(`{"action":"dismiss"}`))
	req.SetPathValue("id", strconv.FormatInt(p.ID, 10))
	rec := httptest.NewRecorder()
	s.decidePendingScope(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("dismiss status=%d body=%s", rec.Code, rec.Body.String())
	}
	row, err := pg.Assets().GetPendingScope(p.ID)
	if err != nil {
		t.Fatal(err)
	}
	if row.Status != "dismissed" {
		t.Fatalf("dismiss 后 status=%q", row.Status)
	}
	scopes, err := pg.Assets().ListTaskScope(task.ID)
	if err != nil {
		t.Fatal(err)
	}
	for _, sc := range scopes {
		if sc.Kind == "cidr" && sc.Net == "10.0.8.0/24" {
			t.Fatalf("dismiss 不应写入 task_scope: %+v", sc)
		}
	}
}

func TestApproveAllPendingScope(t *testing.T) {
	s, pg := newScopeTestServer(t)
	task := newScopeTestTask(t, pg, "approve-all")
	for _, v := range []string{"10.0.9.0/24", "10.0.10.0/24"} {
		if _, err := pg.Assets().UpsertPendingScope(task.ID, "cidr", v); err != nil {
			t.Fatal(err)
		}
	}
	req := httptest.NewRequest(http.MethodPost,
		"/api/tasks/"+strconv.FormatInt(task.ID, 10)+"/pending-scope/approve-all", nil)
	req.SetPathValue("id", strconv.FormatInt(task.ID, 10))
	rec := httptest.NewRecorder()
	s.approveAllPendingScope(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("approve-all status=%d body=%s", rec.Code, rec.Body.String())
	}
	var out struct {
		Approved int `json:"approved"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil || out.Approved != 2 {
		t.Fatalf("approve-all 返回异常: %s (%v)", rec.Body.String(), err)
	}
	scopes, err := pg.Assets().ListTaskScope(task.ID)
	if err != nil {
		t.Fatal(err)
	}
	if len(scopes) != 2 {
		t.Fatalf("task_scope 行数=%d, want 2: %+v", len(scopes), scopes)
	}
}

func TestSessionHandoffDedupes(t *testing.T) {
	s, pg := newScopeTestServer(t)
	src := newScopeTestTask(t, pg, "handoff-src")
	assetID, err := pg.Assets().UpsertIP(db.UpsertIPReq{IP: "10.9.9.9", TaskID: src.ID})
	if err != nil {
		t.Fatal(err)
	}
	store := db.NewSessionStore(pg)
	sessID, err := store.Create(context.Background(), db.SessionCreate{
		TaskID: src.ID, AssetID: assetID, Name: "foothold", Kind: "http_php",
		URL: "http://10.9.9.9/shell.php", Host: "10.9.9.9", Status: "alive",
	})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = store.Delete(context.Background(), sessID) })

	var first struct {
		TaskID   string `json:"task_id"`
		Existing bool   `json:"existing"`
	}
	call := func() (int, []byte) {
		req := httptest.NewRequest(http.MethodPost, "/api/sessions/"+strconv.FormatInt(sessID, 10)+"/handoff", nil)
		req.SetPathValue("id", strconv.FormatInt(sessID, 10))
		rec := httptest.NewRecorder()
		s.sessionHandoff(rec, req)
		return rec.Code, rec.Body.Bytes()
	}
	code, body := call()
	if code != http.StatusOK {
		t.Fatalf("首次 handoff status=%d body=%s", code, body)
	}
	if err := json.Unmarshal(body, &first); err != nil {
		t.Fatal(err)
	}
	childID, _ := strconv.ParseInt(first.TaskID, 10, 64)
	if childID <= 0 || first.Existing {
		t.Fatalf("首次 handoff 返回异常: %s", body)
	}
	t.Cleanup(func() { _ = pg.DeleteTask(childID) })

	// 子任务继承源任务关联，初始 scope 只有立足点 /32。
	var rel int
	if err := pg.QueryRow(`SELECT count(*) FROM task_relations WHERE task_id=$1 AND source_task_id=$2`,
		childID, src.ID).Scan(&rel); err != nil {
		t.Fatal(err)
	}
	if rel != 1 {
		t.Fatalf("子任务未继承源任务关系: %d", rel)
	}
	scope, err := pg.Assets().ListTaskScope(childID)
	if err != nil {
		t.Fatal(err)
	}
	if len(scope) != 1 || scope[0].Kind != "ip" || scope[0].Net != "10.9.9.9/32" {
		t.Fatalf("初始 scope 异常: %+v", scope)
	}

	// 重复交接返回同一任务。
	var second struct {
		TaskID   string `json:"task_id"`
		Existing bool   `json:"existing"`
	}
	code, body = call()
	if code != http.StatusOK {
		t.Fatalf("重复 handoff status=%d body=%s", code, body)
	}
	if err := json.Unmarshal(body, &second); err != nil {
		t.Fatal(err)
	}
	if second.TaskID != first.TaskID || !second.Existing {
		t.Fatalf("重复交接未去重: first=%s second=%s existing=%v", first.TaskID, second.TaskID, second.Existing)
	}
}
