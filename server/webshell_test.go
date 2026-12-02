package server

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"

	"github.com/3169417664/kaiyang/db"
	"github.com/3169417664/kaiyang/vault"
)

func TestValidateWebshellTemplate(t *testing.T) {
	cases := []struct {
		url, tpl, enc string
		ok            bool
	}{
		{"http://x/shell.php", "cmd={cmd}", "raw", true},
		{"http://x/shell.php?cmd={cmd}", "", "raw", true},
		{"http://x/shell.php?pass={b64}", "", "base64", true},
		{"http://x/shell.php", "cmd={b64}", "base64", true},
		// 无占位符 → 拒绝
		{"http://x/shell.php", "cmd=id", "raw", false},
		// 编码与占位符不匹配 → 拒绝
		{"http://x/shell.php", "cmd={cmd}", "base64", false},
		{"http://x/shell.php", "cmd={b64}", "raw", false},
	}
	for _, tc := range cases {
		err := validateWebshellTemplate(tc.url, tc.tpl, tc.enc)
		if (err == nil) != tc.ok {
			t.Errorf("validate(%q,%q,%q) err=%v, want ok=%v", tc.url, tc.tpl, tc.enc, err, tc.ok)
		}
	}
}

func TestProbeCommandTokenUnique(t *testing.T) {
	a, b := probeCommandToken(), probeCommandToken()
	if a == b || !strings.HasPrefix(a, "kaiyang_probe_") {
		t.Fatalf("探活标记必须唯一且带前缀，收到 %q / %q", a, b)
	}
}

func TestPreviewAndRedact(t *testing.T) {
	if got := previewText("abcdef", 3); got != "abc…" {
		t.Fatalf("previewText=%q", got)
	}
	if got := redactWebshellURL("http://x/shell.php?cmd=id&x=1#frag"); got != "http://x/shell.php?{cmd}" {
		t.Fatalf("redactWebshellURL=%q", got)
	}
}

func webshellTestEnv(t *testing.T) (*db.DB, *vault.Store) {
	t.Helper()
	dsn, _, err := db.DSN()
	if err != nil || dsn == "" {
		t.Skip("requires POJUN_PG_DSN")
	}
	d, err := db.Open(dsn)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = d.Close() })
	dir := t.TempDir()
	vs, err := vault.Open(dir, dir, d)
	if err != nil {
		t.Fatal(err)
	}
	return d, vs
}

func webshellTestTask(t *testing.T, d *db.DB, name string) int64 {
	t.Helper()
	task, err := d.CreateTask(name, "goal", nil, 600, 0)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = d.DeleteTask(task.ID) })
	return task.ID
}

func TestWebshellCreateExecAudit(t *testing.T) {
	d, vs := webshellTestEnv(t)
	taskID := webshellTestTask(t, d, "webshell exec test")
	target := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		_, _ = w.Write([]byte("echo:" + string(b)))
	}))
	defer target.Close()
	s := &Server{m: &Manager{pg: d}, vault: vs}

	body := fmt.Sprintf(`{"task_id":%d,"name":"t","url":%q,"method":"POST","body_template":"cmd={cmd}","encoding":"raw","authorized":true}`, taskID, target.URL)
	rec := httptest.NewRecorder()
	s.createWebshell(rec, httptest.NewRequest("POST", "/api/webshells", strings.NewReader(body)))
	if rec.Code != 200 {
		t.Fatalf("create status=%d body=%s", rec.Code, rec.Body.String())
	}
	var created struct {
		ID int64 `json:"id"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &created); err != nil || created.ID == 0 {
		t.Fatalf("解析 id 失败: %v %s", err, rec.Body.String())
	}

	// 列表不得回显请求模板 secret。
	recList := httptest.NewRecorder()
	s.listWebshells(recList, httptest.NewRequest("GET", "/api/webshells?task_id="+strconv.FormatInt(taskID, 10), nil))
	if recList.Code != 200 || strings.Contains(recList.Body.String(), "cmd={cmd}") {
		t.Fatalf("列表泄露模板或失败: status=%d body=%s", recList.Code, recList.Body.String())
	}
	if !strings.Contains(recList.Body.String(), `"has_template":true`) {
		t.Fatalf("列表应标记 has_template: %s", recList.Body.String())
	}

	rec2 := httptest.NewRecorder()
	req2 := httptest.NewRequest("POST", "/api/webshells/x/exec", strings.NewReader(`{"command":"id"}`))
	req2.SetPathValue("id", strconv.FormatInt(created.ID, 10))
	s.execWebshell(rec2, req2)
	if rec2.Code != 200 || !strings.Contains(rec2.Body.String(), "echo:cmd=id") {
		t.Fatalf("exec status=%d body=%s", rec2.Code, rec2.Body.String())
	}

	var n int
	if err := d.QueryRow(`SELECT count(*) FROM webshell_audit WHERE webshell_id=$1`, created.ID).Scan(&n); err != nil || n == 0 {
		t.Fatalf("审计未写入: %v n=%d", err, n)
	}
	var status int
	var method, rawURL, preview string
	if err := d.QueryRow(`SELECT status,method,url,response_preview FROM webshell_audit WHERE webshell_id=$1 ORDER BY id DESC LIMIT 1`, created.ID).
		Scan(&status, &method, &rawURL, &preview); err != nil {
		t.Fatal(err)
	}
	if status != 200 || method != "POST" || !strings.Contains(preview, "echo:cmd=id") {
		t.Fatalf("审计证据不完整: status=%d method=%q preview=%q", status, method, preview)
	}
	if strings.Contains(rawURL, "cmd=id") {
		t.Fatalf("审计 URL 应脱敏命令，收到 %q", rawURL)
	}
}

// 回归（本地靶场实测）：探活返回 HTTP 200 但响应里没有探活标记时 last_error 非空，
// 必须算“失联”。旧实现只看 last_status，把 200 的假 shell 计成存活，台账统计虚高。
func TestWebshellAliveRequiresProbeMarker(t *testing.T) {
	d, _ := webshellTestEnv(t)
	taskID := webshellTestTask(t, d, "webshell alive test")
	insert := func(name string, status int, probeErr string) int64 {
		var id int64
		err := d.QueryRow(`INSERT INTO webshells(task_id,name,url,method,credential_id,body_template,encoding,authorized,last_status,last_checked_at,last_error)
VALUES($1,$2,'http://127.0.0.1:1/x','GET',1,'cmd={cmd}','raw',true,$3,now(),$4) RETURNING id`,
			taskID, name, status, probeErr).Scan(&id)
		if err != nil {
			t.Fatal(err)
		}
		return id
	}
	aliveID := insert("alive", 200, "")
	fakeID := insert("http200-but-no-marker", 200, "HTTP 200，响应中未找到探活标记")
	deadID := insert("dead", 404, "HTTP 404，响应中未找到探活标记")

	s := &Server{m: &Manager{pg: d}}
	list := func(status string) (ids []int64, stats map[string]any) {
		rec := httptest.NewRecorder()
		s.listWebshells(rec, httptest.NewRequest("GET", "/api/webshells?task_id="+strconv.FormatInt(taskID, 10)+"&status="+status, nil))
		if rec.Code != 200 {
			t.Fatalf("list(%s) status=%d body=%s", status, rec.Code, rec.Body.String())
		}
		var out struct {
			Webshells []struct {
				ID int64 `json:"id"`
			} `json:"webshells"`
			Stats map[string]any `json:"stats"`
		}
		if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
			t.Fatalf("解析 list(%s): %v %s", status, err, rec.Body.String())
		}
		for _, x := range out.Webshells {
			ids = append(ids, x.ID)
		}
		return ids, out.Stats
	}
	alive, _ := list("alive")
	if len(alive) != 1 || alive[0] != aliveID {
		t.Fatalf("alive 过滤应只含带标记的 shell，收到 %v", alive)
	}
	_, stats := list("")
	if stats["alive"] != float64(1) || stats["dead"] != float64(2) {
		t.Fatalf("stats 应为 alive=1 dead=2，收到 %v", stats)
	}
	dead, _ := list("dead")
	if len(dead) != 2 || dead[0] != deadID || dead[1] != fakeID {
		t.Fatalf("dead 过滤应含 404 与“200 但无标记”两条，收到 %v", dead)
	}
}

// 回归（本地靶场实测）：GET 型 shell 的 {cmd} 只在 URL 上、body_template 为空，
// 创建接口曾一律要求 body_template 含占位符，导致这类 shell 无法登记。
func TestWebshellCreateGETURLTemplate(t *testing.T) {
	d, vs := webshellTestEnv(t)
	taskID := webshellTestTask(t, d, "webshell get test")
	target := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte("query:" + r.URL.RawQuery))
	}))
	defer target.Close()
	s := &Server{m: &Manager{pg: d}, vault: vs}

	body := fmt.Sprintf(`{"task_id":%d,"name":"get","url":%q,"method":"GET","body_template":"","encoding":"raw","authorized":true}`, taskID, target.URL+"/?cmd={cmd}")
	rec := httptest.NewRecorder()
	s.createWebshell(rec, httptest.NewRequest("POST", "/api/webshells", strings.NewReader(body)))
	if rec.Code != 200 {
		t.Fatalf("GET shell create status=%d body=%s", rec.Code, rec.Body.String())
	}
	var created struct {
		ID int64 `json:"id"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &created); err != nil || created.ID == 0 {
		t.Fatalf("解析 id 失败: %v %s", err, rec.Body.String())
	}
	rec2 := httptest.NewRecorder()
	req2 := httptest.NewRequest("POST", "/api/webshells/x/exec", strings.NewReader(`{"command":"echo hi"}`))
	req2.SetPathValue("id", strconv.FormatInt(created.ID, 10))
	s.execWebshell(rec2, req2)
	if rec2.Code != 200 || !strings.Contains(rec2.Body.String(), "query:cmd=echo") {
		t.Fatalf("GET shell exec status=%d body=%s", rec2.Code, rec2.Body.String())
	}
}

// v0.9.66：WebShell 目标用自签证书/IP 证书（无 IP SAN）时必须能执行。
func TestWebshellExecSelfSignedTLS(t *testing.T) {
	d, vs := webshellTestEnv(t)
	taskID := webshellTestTask(t, d, "webshell tls test")
	target := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		_, _ = w.Write([]byte("tls-echo:" + string(b)))
	}))
	defer target.Close()
	s := &Server{m: &Manager{pg: d}, vault: vs}

	body := fmt.Sprintf(`{"task_id":%d,"name":"tls","url":%q,"method":"POST","body_template":"cmd={cmd}","encoding":"raw","authorized":true}`, taskID, target.URL)
	rec := httptest.NewRecorder()
	s.createWebshell(rec, httptest.NewRequest("POST", "/api/webshells", strings.NewReader(body)))
	if rec.Code != 200 {
		t.Fatalf("create status=%d body=%s", rec.Code, rec.Body.String())
	}
	var created struct {
		ID int64 `json:"id"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &created); err != nil || created.ID == 0 {
		t.Fatalf("解析 id 失败: %v %s", err, rec.Body.String())
	}
	rec2 := httptest.NewRecorder()
	req2 := httptest.NewRequest("POST", "/api/webshells/x/exec", strings.NewReader(`{"command":"id"}`))
	req2.SetPathValue("id", strconv.FormatInt(created.ID, 10))
	s.execWebshell(rec2, req2)
	if rec2.Code != 200 || !strings.Contains(rec2.Body.String(), "tls-echo:cmd=id") {
		t.Fatalf("自签 TLS WebShell 执行失败: status=%d body=%s", rec2.Code, rec2.Body.String())
	}
}

func TestValidateWebshellTargetRejectsMetadata(t *testing.T) {
	for _, raw := range []string{
		"http://169.254.169.254/latest/meta-data/",
		"http://metadata.google.internal/computeMetadata/v1/",
		"http://100.100.100.200/latest/meta-data/",
		"file:///etc/passwd",
	} {
		if err := validateWebshellTarget(raw); err == nil {
			t.Fatalf("应拒绝 %q", raw)
		}
	}
	for _, raw := range []string{"http://10.0.0.5/shell.php", "https://target.example/x"} {
		if err := validateWebshellTarget(raw); err != nil {
			t.Fatalf("应允许授权目标 %q: %v", raw, err)
		}
	}
}
