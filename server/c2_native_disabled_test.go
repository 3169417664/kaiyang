package server

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// 未初始化（PG / vault 缺失）时，所有原生 C2 管理接口必须统一返回 503
// 「未启用」，而不是空列表或 500——空列表会被前端误当成「已启用但无数据」。
func TestC2NativeAPIsReportDisabled(t *testing.T) {
	s := &Server{} // c2native == nil
	cases := []struct {
		name string
		h    http.HandlerFunc
		req  *http.Request
	}{
		{"list listeners", s.c2ListListeners, httptest.NewRequest(http.MethodGet, "/api/c2n/listeners", nil)},
		{"create listener", s.c2CreateListener, httptest.NewRequest(http.MethodPost, "/api/c2n/listeners", strings.NewReader("{}"))},
		{"start listener", s.c2StartListener, httptest.NewRequest(http.MethodPost, "/api/c2n/listeners/1/start", nil)},
		{"stop listener", s.c2StopListener, httptest.NewRequest(http.MethodPost, "/api/c2n/listeners/1/stop", nil)},
		{"delete listener", s.c2DeleteListener, httptest.NewRequest(http.MethodDelete, "/api/c2n/listeners/1", nil)},
		{"generate payload", s.c2GeneratePayload, httptest.NewRequest(http.MethodPost, "/api/c2n/listeners/1/payload", strings.NewReader("{}"))},
		{"list sessions", s.c2ListSessions, httptest.NewRequest(http.MethodGet, "/api/c2n/sessions", nil)},
		{"approve session", s.c2SessionApprove, httptest.NewRequest(http.MethodPost, "/api/c2n/sessions/1/approve", strings.NewReader("{}"))},
		{"session tasks", s.c2SessionTasks, httptest.NewRequest(http.MethodGet, "/api/c2n/sessions/1/tasks", nil)},
		{"approve task", s.c2TaskApprove, httptest.NewRequest(http.MethodPost, "/api/c2n/tasks/1/approve", strings.NewReader("{}"))},
		{"cancel task", s.c2TaskCancel, httptest.NewRequest(http.MethodPost, "/api/c2n/tasks/1/cancel", nil)},
		{"list events", s.c2ListEvents, httptest.NewRequest(http.MethodGet, "/api/c2n/events", nil)},
	}
	for _, tc := range cases {
		tc.req.SetPathValue("id", "1")
		rec := httptest.NewRecorder()
		tc.h(rec, tc.req)
		if rec.Code != http.StatusServiceUnavailable {
			t.Errorf("%s: code=%d body=%s，应为 503", tc.name, rec.Code, rec.Body.String())
		}
		if !strings.Contains(rec.Body.String(), "未启用") {
			t.Errorf("%s: 响应未说明未启用: %s", tc.name, rec.Body.String())
		}
	}
}

// Payload Lab 的纯读/纯计算端点不依赖 PG：模板列表与静态自检必须可用。
func TestPayloadLabPureEndpoints(t *testing.T) {
	s := &Server{}
	rec := httptest.NewRecorder()
	s.payloadLabTemplates(rec, httptest.NewRequest(http.MethodGet, "/api/payload-lab/templates", nil))
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), "php-eval") {
		t.Fatalf("templates: code=%d body=%s", rec.Code, rec.Body.String())
	}

	rec = httptest.NewRecorder()
	s.payloadLabScan(rec, httptest.NewRequest(http.MethodPost, "/api/payload-lab/scan",
		strings.NewReader(`{"source":"-----BEGIN PRIVATE KEY-----"}`)))
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), `"clean":false`) {
		t.Fatalf("scan must flag private key: code=%d body=%s", rec.Code, rec.Body.String())
	}
}
