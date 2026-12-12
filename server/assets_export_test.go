package server

import (
	"bytes"
	"encoding/csv"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/3169417664/kaiyang/db"
)

// readAssetExportCSV 校验 UTF-8 BOM 并按 CSV 解析响应正文。BOM 是 Excel 正确
// 显示中文表头的前提，所以在测试里也把它当成契约的一部分。
func readAssetExportCSV(t *testing.T, rec *httptest.ResponseRecorder) [][]string {
	t.Helper()
	body := rec.Body.Bytes()
	if !bytes.HasPrefix(body, []byte{0xEF, 0xBB, 0xBF}) {
		t.Fatalf("CSV 缺少 UTF-8 BOM: %q", body[:min(len(body), 8)])
	}
	rows, err := csv.NewReader(bytes.NewReader(body[3:])).ReadAll()
	if err != nil {
		t.Fatalf("解析 CSV 失败: %v", err)
	}
	return rows
}

func assertAssetExportHeaders(t *testing.T, rec *httptest.ResponseRecorder) {
	t.Helper()
	if rec.Code != http.StatusOK {
		t.Fatalf("status=%d body=%s", rec.Code, rec.Body.String())
	}
	if got := rec.Header().Get("Content-Type"); got != "text/csv; charset=utf-8" {
		t.Fatalf("Content-Type=%q", got)
	}
	cd := rec.Header().Get("Content-Disposition")
	if !strings.HasPrefix(cd, `attachment; filename="assets-`) || !strings.HasSuffix(cd, `.csv"`) {
		t.Fatalf("Content-Disposition=%q", cd)
	}
}

func TestExportAssetsByCompanyCSV(t *testing.T) {
	m, err := NewManager(t.TempDir(), "")
	if err != nil {
		t.Skipf("postgres unavailable (%v)", err)
	}
	defer m.Close()

	stamp := time.Now().UnixNano()
	domain := fmt.Sprintf("export-company-%d.example", stamp)
	companyID, _, _, _, _, err := m.pg.Companies().CreateCompanyWithScope(
		fmt.Sprintf("Export Company %d", stamp), "",
		[]db.ScopeInput{{Kind: "domain", Value: domain}}, "test",
	)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = m.pg.Companies().DeleteCompany(companyID) }()

	rootID, err := m.pg.Assets().UpsertRootDomain(db.UpsertRootDomainReq{Domain: domain})
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _, _ = m.pg.Assets().DeleteByIDs([]int64{rootID}) }()
	wantRows, err := m.pg.Assets().CountByCompany(companyID, "")
	if err != nil {
		t.Fatal(err)
	}
	if wantRows != 1 {
		t.Fatalf("测试前置数据行数=%d，期望 1（domain=%s）", wantRows, domain)
	}

	s := &Server{m: m}
	req := httptest.NewRequest(http.MethodGet, fmt.Sprintf("/api/assets/export?company_id=%d", companyID), nil)
	rec := httptest.NewRecorder()
	s.exportAssets(rec, req)
	assertAssetExportHeaders(t, rec)

	rows := readAssetExportCSV(t, rec)
	if len(rows) != wantRows+1 {
		t.Fatalf("CSV 行数=%d，期望表头+%d 行: %+v", len(rows), wantRows, rows)
	}
	wantHeader := []string{"资产ID", "类型", "值", "企业", "任务ID", "来源", "最后更新", "备注/标题"}
	if strings.Join(rows[0], "|") != strings.Join(wantHeader, "|") {
		t.Fatalf("表头=%v，期望=%v", rows[0], wantHeader)
	}
	row := rows[1]
	if row[1] != "root_domain" || row[2] != domain {
		t.Fatalf("数据行类型/值异常: %+v", row)
	}
	if row[3] != fmt.Sprintf("Export Company %d", stamp) {
		t.Fatalf("企业列=%q，期望企业名", row[3])
	}
}

func TestExportAssetsByTaskCSV(t *testing.T) {
	m, err := NewManager(t.TempDir(), "")
	if err != nil {
		t.Skipf("postgres unavailable (%v)", err)
	}
	defer m.Close()

	task, err := m.CreateTaskWithOptions("export task", "goal", db.TaskCreateOptions{})
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _, _ = m.DeleteTask(task.ID, DeleteTaskOptions{}) }()
	taskID := mustTaskID(t, task.ID)

	stamp := time.Now().UnixNano()
	domain := fmt.Sprintf("export-task-%d.example", stamp)
	rootID, err := m.pg.Assets().UpsertRootDomain(db.UpsertRootDomainReq{Domain: domain, TaskID: taskID})
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _, _ = m.pg.Assets().DeleteByIDs([]int64{rootID}) }()
	wantRows, err := m.pg.Assets().CountByTask(taskID, "root_domain")
	if err != nil {
		t.Fatal(err)
	}
	if wantRows != 1 {
		t.Fatalf("测试前置数据行数=%d，期望 1（domain=%s）", wantRows, domain)
	}

	s := &Server{m: m}
	req := httptest.NewRequest(http.MethodGet, fmt.Sprintf("/api/assets/export?task_id=%d&type=root_domain", taskID), nil)
	rec := httptest.NewRecorder()
	s.exportAssets(rec, req)
	assertAssetExportHeaders(t, rec)

	rows := readAssetExportCSV(t, rec)
	if len(rows) != wantRows+1 {
		t.Fatalf("CSV 行数=%d，期望表头+%d 行: %+v", len(rows), wantRows, rows)
	}
	row := rows[1]
	if row[2] != domain {
		t.Fatalf("task_id 过滤未命中目标资产: %+v", row)
	}
	if row[4] != fmt.Sprintf("%d", taskID) {
		t.Fatalf("任务ID列=%q，期望 %d", row[4], taskID)
	}
}

// TestAssetExportCSVRowFormatting 覆盖不依赖数据库的列格式契约：企业名映射、
// 多任务 ID 拼接、来源回退、每类资产「值」列的取值。
func TestAssetExportCSVRowFormatting(t *testing.T) {
	companyID := int64(42)
	port := 8443
	a := &db.Asset{
		ID:                7,
		Type:              "service",
		CompanyID:         &companyID,
		TaskIDs:           []int64{3, 9},
		URL:               "https://admin.example.com/login",
		Port:              &port,
		PageTitle:         "管理后台",
		LastSeen:          "2026-12-12 10:00:00+08",
		TaskSourceSummary: "来自任务 3 的接口探测",
	}
	row := assetExportCSVRow(a, map[int64]string{companyID: "Acme"})
	want := []string{
		"7", "service", "https://admin.example.com/login", "Acme", "3,9",
		"来自任务 3 的接口探测", "2026-12-12 10:00:00+08", "管理后台",
	}
	if strings.Join(row, "|") != strings.Join(want, "|") {
		t.Fatalf("CSV 行=%v，期望=%v", row, want)
	}

	cases := []struct {
		name string
		a    *db.Asset
		want string
	}{
		{"root_domain", &db.Asset{Type: "root_domain", Domain: "example.com"}, "example.com"},
		{"ip", &db.Asset{Type: "ip", IP: "203.0.113.10"}, "203.0.113.10"},
		{"app", &db.Asset{Type: "app", BundleID: "com.example.app"}, "com.example.app"},
		{"service host:port", &db.Asset{Type: "service", Domain: "db.example.com", Port: &port}, "db.example.com:8443"},
		{"endpoint", &db.Asset{Type: "endpoint", Method: "POST", URL: "https://api.example.com/v1"}, "POST https://api.example.com/v1"},
	}
	for _, tc := range cases {
		if got := assetExportValue(tc.a); got != tc.want {
			t.Fatalf("%s: value=%q，期望 %q", tc.name, got, tc.want)
		}
	}
}

func TestExportAssetsRejectsInvalidDSL(t *testing.T) {
	m, err := NewManager(t.TempDir(), "")
	if err != nil {
		t.Skipf("postgres unavailable (%v)", err)
	}
	defer m.Close()

	s := &Server{m: m}
	req := httptest.NewRequest(http.MethodGet, "/api/assets/export?dsl=(", nil)
	rec := httptest.NewRecorder()
	s.exportAssets(rec, req)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("非法 DSL status=%d body=%s", rec.Code, rec.Body.String())
	}
	if !strings.Contains(rec.Body.String(), `"error"`) {
		t.Fatalf("非法 DSL 未返回 JSON error: %s", rec.Body.String())
	}
	if ct := rec.Header().Get("Content-Type"); strings.Contains(ct, "csv") {
		t.Fatalf("非法 DSL 不应进入 CSV 输出: Content-Type=%q", ct)
	}
}
