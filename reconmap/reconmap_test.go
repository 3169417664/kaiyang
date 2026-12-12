package reconmap

import (
	"context"
	"encoding/base64"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
)

// FOFA：查询串要 base64 进 qbase64、凭据随请求带上、结果按 fields 顺序映射。
func TestSearchFOFA(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		q, _ := url.ParseQuery(r.URL.RawQuery)
		if q.Get("key") != "k" || q.Get("email") != "e@x" {
			t.Errorf("凭据参数没带上: %s", r.URL.RawQuery)
		}
		raw, _ := base64.StdEncoding.DecodeString(q.Get("qbase64"))
		if string(raw) != `domain="example.com"` {
			t.Errorf("qbase64 还原失败: %q", raw)
		}
		_, _ = w.Write([]byte(`{"error":false,"size":1,"results":[["https://a.example.com","1.2.3.4","443","https","example.com","标题","nginx"]]}`))
	}))
	defer srv.Close()

	s := New([]Credential{{Provider: ProviderFOFA, Email: "e@x", Key: "k"}}).WithBaseURL(ProviderFOFA, srv.URL)
	res, err := s.Search(context.Background(), ProviderFOFA, `domain="example.com"`, 5)
	if err != nil {
		t.Fatalf("查询失败: %v", err)
	}
	if len(res.Hits) != 1 {
		t.Fatalf("期望 1 条，得到 %d", len(res.Hits))
	}
	h := res.Hits[0]
	if h.IP != "1.2.3.4" || h.Port != 443 || h.Domain != "example.com" || h.Title != "标题" || h.Server != "nginx" {
		t.Fatalf("字段映射不对: %+v", h)
	}
}

// FOFA 返回 error:true 时要原样把平台错误带出来，不能当成"没查到"。
func TestSearchFOFAError(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"error":true,"errmsg":"[-1] 账号无效"}`))
	}))
	defer srv.Close()
	s := New([]Credential{{Provider: ProviderFOFA, Email: "e@x", Key: "bad"}}).WithBaseURL(ProviderFOFA, srv.URL)
	_, err := s.Search(context.Background(), ProviderFOFA, `domain="x"`, 5)
	if err == nil || !strings.Contains(err.Error(), "账号无效") {
		t.Fatalf("应带出平台错误，实际: %v", err)
	}
}

// Hunter：search 必须 base64url 且无 padding；code!=200 视为失败。
func TestSearchHunter(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		q, _ := url.ParseQuery(r.URL.RawQuery)
		enc := q.Get("search")
		if strings.Contains(enc, "=") {
			t.Errorf("Hunter 的 search 不应带 padding: %s", enc)
		}
		raw, err := base64.RawURLEncoding.DecodeString(enc)
		if err != nil || string(raw) != `domain="x.com"` {
			t.Errorf("search 解码失败: %v %q", err, raw)
		}
		_, _ = w.Write([]byte(`{"code":200,"message":"ok","data":{"total":1,"rest_quota":99,"arr":[{"url":"https://x.com","ip":"9.9.9.9","port":443,"domain":"x.com","web_title":"X","component":["nginx"],"protocol":"https"}]}}`))
	}))
	defer srv.Close()
	s := New([]Credential{{Provider: ProviderHunter, Key: "k"}}).WithBaseURL(ProviderHunter, srv.URL)
	res, err := s.Search(context.Background(), ProviderHunter, `domain="x.com"`, 5)
	if err != nil {
		t.Fatalf("查询失败: %v", err)
	}
	if len(res.Hits) != 1 || res.Hits[0].IP != "9.9.9.9" || res.Hits[0].Product != "nginx" {
		t.Fatalf("字段映射不对: %+v", res.Hits)
	}
	if !strings.Contains(res.Quota, "99") {
		t.Fatalf("额度信息缺失: %q", res.Quota)
	}
}

// Quake：POST + X-QuakeToken，code==0 才算成功。
func TestSearchQuake(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			t.Errorf("Quake 必须 POST，实际 %s", r.Method)
		}
		if r.Header.Get("X-QuakeToken") != "tok" {
			t.Errorf("缺少 X-QuakeToken")
		}
		_, _ = w.Write([]byte(`{"code":0,"message":"ok","meta":{"pagination":{"total":1}},"data":[{"ip":"8.8.8.8","port":53,"hostname":"dns.google","domain":"google.com","service":{"name":"dns","http":{"title":"","server":""}}}]}`))
	}))
	defer srv.Close()
	s := New([]Credential{{Provider: ProviderQuake, Key: "tok"}}).WithBaseURL(ProviderQuake, srv.URL)
	res, err := s.Search(context.Background(), ProviderQuake, `domain: "google.com"`, 5)
	if err != nil {
		t.Fatalf("查询失败: %v", err)
	}
	if len(res.Hits) != 1 || res.Hits[0].IP != "8.8.8.8" || res.Hits[0].Port != 53 {
		t.Fatalf("字段映射不对: %+v", res.Hits)
	}
}

// 平台未配置时返回 ErrNoKey，而不是空结果。
func TestSearchNoKey(t *testing.T) {
	s := New(nil)
	if _, err := s.Search(context.Background(), ProviderFOFA, `domain="x"`, 5); err == nil {
		t.Fatal("未配置 key 时应报错")
	} else if !strings.Contains(err.Error(), "未配置") {
		t.Fatalf("错误信息应说明未配置: %v", err)
	}
}

// 不支持的平台名要明确拒绝。
func TestSearchUnknownProvider(t *testing.T) {
	s := New([]Credential{{Provider: "shodan", Key: "k"}})
	if _, err := s.Search(context.Background(), "shodan", "q", 1); err == nil {
		t.Fatal("不支持的平台应报错")
	}
}
