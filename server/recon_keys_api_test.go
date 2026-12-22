package server

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/3169417664/kaiyang/reconmap"
)

// 综合备案查询配置：不泄露 key、掩码回存保留原值、base 校验、测试接口走 httptest,
// 以及 GET /api/recon-keys 默认返回 icp.base_url。需要真实 PG（未配置则跳过）。
func TestReconKeysICPConfigAndTest(t *testing.T) {
	m, err := NewManager(t.TempDir(), "")
	if err != nil {
		t.Skipf("postgres unavailable (%v) — skipping", err)
	}
	keys := []string{settingReconICPKey, settingReconICPBase}
	type saved struct {
		value string
		ok    bool
	}
	old := map[string]saved{}
	for _, k := range keys {
		v, ok, gerr := m.pg.GetSetting(k)
		if gerr != nil {
			t.Fatalf("snapshot %s: %v", k, gerr)
		}
		old[k] = saved{v, ok}
	}
	defer func() {
		for k, s := range old {
			if s.ok {
				_ = m.pg.SetSetting(k, s.value)
			} else {
				_, _ = m.pg.Exec(`DELETE FROM settings WHERE key=$1`, k)
			}
		}
		m.Close()
	}()
	for _, k := range keys {
		if _, err := m.pg.Exec(`DELETE FROM settings WHERE key=$1`, k); err != nil {
			t.Fatalf("delete %s: %v", k, err)
		}
	}

	s := &Server{m: m}
	call := func(method, path string, body any, handler http.HandlerFunc) (int, map[string]any, string) {
		var req *http.Request
		if body != nil {
			b, _ := json.Marshal(body)
			req = httptest.NewRequest(method, path, strings.NewReader(string(b)))
		} else {
			req = httptest.NewRequest(method, path, nil)
		}
		w := httptest.NewRecorder()
		handler(w, req)
		raw := w.Body.String()
		var out map[string]any
		_ = json.Unmarshal(w.Body.Bytes(), &out)
		return w.Code, out, raw
	}

	// 默认：未配置 key，base_url 回显默认端点。
	code, out, raw := call(http.MethodGet, "/api/recon-keys", nil, s.getReconKeys)
	if code != 200 {
		t.Fatalf("GET /api/recon-keys = %d %s", code, raw)
	}
	icp, _ := out["icp"].(map[string]any)
	if icp == nil || icp["has_key"] != false || icp["base_url"] != reconmap.DefaultICPBase {
		t.Fatalf("默认 icp 配置不对: %s", raw)
	}

	// 保存 key + base：响应与 GET 均不得回显 key 原文；base 去尾斜杠。
	code, _, raw = call(http.MethodPut, "/api/recon-keys", map[string]any{
		"icp_key":  "secret-icp-key",
		"icp_base": "https://example.test/",
	}, s.putReconKeys)
	if code != 200 || strings.Contains(raw, "secret-icp-key") {
		t.Fatalf("PUT 失败或泄露 key: code=%d body=%s", code, raw)
	}
	code, out, raw = call(http.MethodGet, "/api/recon-keys", nil, s.getReconKeys)
	if code != 200 || strings.Contains(raw, "secret-icp-key") {
		t.Fatalf("GET 泄露 key: code=%d body=%s", code, raw)
	}
	icp, _ = out["icp"].(map[string]any)
	if icp["has_key"] != true || icp["base_url"] != "https://example.test" {
		t.Fatalf("保存后 icp 配置不对: %s", raw)
	}

	// 掩码回存（前端原样回传）必须保留真 key。
	code, _, raw = call(http.MethodPut, "/api/recon-keys", map[string]any{"icp_key": maskedKeyPlaceholder}, s.putReconKeys)
	if code != 200 {
		t.Fatalf("掩码回存失败: %d %s", code, raw)
	}
	if got, _, _ := m.pg.GetSetting(settingReconICPKey); got != "secret-icp-key" {
		t.Fatalf("掩码回存覆盖了原 key: %q", got)
	}

	// 非法 base 拒绝。
	code, _, _ = call(http.MethodPut, "/api/recon-keys", map[string]any{"icp_base": "ftp://example.test"}, s.putReconKeys)
	if code != http.StatusBadRequest {
		t.Fatalf("非法 base 应 400，实际 %d", code)
	}

	// 测试接口：指向 httptest 假服务，确认带 key、t 参数并返回可用提示。
	fake := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		if r.URL.Path != "/api/icpbv" || q.Get("key") != "secret-icp-key" || q.Get("t") != "测试公司" || q.Get("apptype") != "web" {
			t.Errorf("测试接口请求不对: %s?%s", r.URL.Path, r.URL.RawQuery)
		}
		_, _ = w.Write([]byte(`{"code":200,"msg":"ok","data":{"list":[{"domain":"a.example.com","unitName":"测试公司"}],"total":1,"pages":1,"page":1}}`))
	}))
	defer fake.Close()
	if err := m.pg.SetSetting(settingReconICPBase, fake.URL); err != nil {
		t.Fatal(err)
	}
	code, out, raw = call(http.MethodPost, "/api/recon-keys/test", map[string]any{"provider": "icp", "keyword": "测试公司"}, s.testReconKey)
	if code != 200 || out["ok"] != true || !strings.Contains(out["message"].(string), "综合备案查询返回 1 条") {
		t.Fatalf("测试接口结果不对: code=%d body=%s", code, raw)
	}
}
