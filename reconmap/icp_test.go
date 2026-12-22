package reconmap

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync"
	"testing"
)

// 综合备案查询：默认三类全查（web/app/mapp），web 会翻页，字段按类型映射。
func TestSearchICPDefaultsAllTypesAndPaginates(t *testing.T) {
	var mu sync.Mutex
	var calls []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/icpbv" {
			t.Errorf("path = %s, want /api/icpbv", r.URL.Path)
		}
		q := r.URL.Query()
		if q.Get("key") != "k" || q.Get("t") != "测试公司" || q.Get("pagesize") != "10" {
			t.Errorf("请求参数不对: %s", r.URL.RawQuery)
		}
		mu.Lock()
		calls = append(calls, q.Get("apptype")+"#"+q.Get("page"))
		mu.Unlock()
		switch q.Get("apptype") + "#" + q.Get("page") {
		case "web#1":
			_, _ = w.Write([]byte(`{"code":200,"msg":"ok","data":{"list":[
				{"domain":"https://a.example.com/path","unitName":"测试公司","serviceLicence":"京ICP备0001号-1","serviceName":"官网A","serviceType":"企业网站"}
			],"total":2,"pages":2,"page":1,"pageSize":10}}`))
		case "web#2":
			_, _ = w.Write([]byte(`{"code":200,"msg":"ok","data":{"list":[
				{"domain":"b.example.com","unitName":"测试公司","serviceLicence":"京ICP备0001号-2","serviceName":"官网B"}
			],"total":2,"pages":2,"page":2,"pageSize":10}}`))
		case "app#1":
			_, _ = w.Write([]byte(`{"code":200,"msg":"ok","data":{"list":[
				{"serviceName":"测试App","unitName":"测试公司","serviceLicence":"京ICP备0001号-3A","serviceType":"应用","bundleId":"com.example.app","version":"1.2.3","updateRecordTime":"2026-01-01","description":"应用说明"}
			],"total":1,"pages":1,"page":1}}`))
		case "mapp#1":
			_, _ = w.Write([]byte(`{"code":200,"msg":"ok","data":{"list":[
				{"serviceName":"测试小程序","unitName":"测试公司","serviceLicence":"京ICP备0001号-4X","appId":"wx123456","serviceType":"小程序"}
			],"total":1,"pages":1,"page":1}}`))
		default:
			_, _ = w.Write([]byte(`{"code":200,"msg":"ok","data":{"list":[],"total":0,"pages":0}}`))
		}
	}))
	defer srv.Close()

	s := New([]Credential{{Provider: ProviderICP, Key: "k", Base: srv.URL}})
	res, err := s.SearchICP(context.Background(), "测试公司", nil, 20)
	if err != nil {
		t.Fatalf("查询失败: %v", err)
	}
	if len(res.Types) != 3 || strings.Join(res.Types, ",") != "web,app,mapp" {
		t.Fatalf("默认类型应为 web,app,mapp，实际 %v", res.Types)
	}
	if len(res.Hits) != 4 {
		t.Fatalf("期望 4 条（2 web + 1 app + 1 mapp），实际 %d: %+v", len(res.Hits), res.Hits)
	}
	byType := map[string][]ICPHit{}
	for _, h := range res.Hits {
		byType[h.Type] = append(byType[h.Type], h)
	}
	if len(byType["web"]) != 2 {
		t.Fatalf("web 翻页应拿到 2 条: %+v", byType["web"])
	}
	if byType["web"][0].Domain != "a.example.com" || byType["web"][0].Name != "a.example.com" ||
		byType["web"][0].ICP != "京ICP备0001号-1" || byType["web"][0].UnitName != "测试公司" {
		t.Fatalf("web 字段映射不对: %+v", byType["web"][0])
	}
	app := byType["app"][0]
	if app.Name != "测试App" || app.BundleID != "com.example.app" || app.ICP != "京ICP备0001号-3A" ||
		app.Version != "1.2.3" || app.ServiceType != "应用" || app.Description != "应用说明" {
		t.Fatalf("app 字段映射不对: %+v", app)
	}
	mini := byType["mapp"][0]
	if mini.Name != "测试小程序" || mini.BundleID != "wx123456" || mini.ICP != "京ICP备0001号-4X" ||
		mini.ServiceType != "小程序" {
		t.Fatalf("mapp 字段映射不对: %+v", mini)
	}
	gotCalls := strings.Join(calls, ",")
	for _, want := range []string{"web#1", "web#2", "app#1", "mapp#1"} {
		if !strings.Contains(gotCalls, want) {
			t.Fatalf("缺少请求 %s，实际调用: %s", want, gotCalls)
		}
	}
}

// 指定 types 与 limit：只查指定类型，跨类型去重后不超过 limit。
func TestSearchICPTypesLimitAndDedup(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("apptype") == "mapp" {
			t.Errorf("指定 web,app 时不应查询 mapp")
		}
		_, _ = w.Write([]byte(`{"code":200,"msg":"ok","data":{"list":[
			{"serviceName":"重复应用","bundleId":"com.x","serviceLicence":"备案1"},
			{"serviceName":"重复应用","bundleId":"com.x","serviceLicence":"备案1"},
			{"serviceName":"第二个应用","bundleId":"com.y","serviceLicence":"备案2"}
		],"total":3,"pages":1,"page":1}}`))
	}))
	defer srv.Close()
	s := New([]Credential{{Provider: ProviderICP, Key: "k", Base: srv.URL}})
	res, err := s.SearchICP(context.Background(), "某公司", []string{"web,app"}, 1)
	if err != nil {
		t.Fatalf("查询失败: %v", err)
	}
	if strings.Join(res.Types, ",") != "web,app" {
		t.Fatalf("types 解析不对: %v", res.Types)
	}
	if len(res.Hits) != 1 {
		t.Fatalf("limit=1 应只返回 1 条，实际 %d", len(res.Hits))
	}
}

// 未配置 key 返回 ErrNoKey；全部类型报错时直接返回平台错误；部分失败时保留命中并记 Errors。
func TestSearchICPErrors(t *testing.T) {
	s := New(nil)
	if _, err := s.SearchICP(context.Background(), "x", nil, 5); err == nil || !strings.Contains(err.Error(), "未配置") {
		t.Fatalf("未配置 key 应提示未配置: %v", err)
	}

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("apptype") == "web" {
			_, _ = w.Write([]byte(`{"code":200,"msg":"ok","data":{"list":[{"domain":"ok.example.com"}],"pages":1,"page":1}}`))
			return
		}
		_, _ = w.Write([]byte(`{"code":403,"msg":"请求密钥KEY不正确！","data":null}`))
	}))
	defer srv.Close()
	s = New([]Credential{{Provider: ProviderICP, Key: "bad", Base: srv.URL}})
	res, err := s.SearchICP(context.Background(), "x", []string{"web", "app"}, 5)
	if err != nil {
		t.Fatalf("部分类型失败不应整体报错: %v", err)
	}
	if len(res.Hits) != 1 || len(res.Errors) == 0 || !strings.Contains(strings.Join(res.Errors, ";"), "403") {
		t.Fatalf("部分失败结果不对: %+v", res)
	}
	if _, err := s.SearchICP(context.Background(), "x", []string{"app"}, 5); err == nil || !strings.Contains(err.Error(), "请求密钥KEY不正确") {
		t.Fatalf("全部类型失败应返回平台错误: %v", err)
	}
	if _, err := s.SearchICP(context.Background(), "x", []string{"wechat"}, 5); err == nil {
		t.Fatal("不支持的类型应报错")
	}
}

// WithBaseURL 支持直接给完整 /api/icpbv 端点；Credential.Base 优先于默认值。
func TestSearchICPBaseURLForms(t *testing.T) {
	body, _ := json.Marshal(map[string]any{"code": 200, "data": map[string]any{"list": []any{}}})
	var gotPath string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotPath = r.URL.Path
		_, _ = w.Write(body)
	}))
	defer srv.Close()
	s := New([]Credential{{Provider: ProviderICP, Key: "k", Base: srv.URL + "/api/icpbv"}})
	if _, err := s.SearchICP(context.Background(), "x", []string{"web"}, 1); err != nil {
		t.Fatalf("查询失败: %v", err)
	}
	if gotPath != "/api/icpbv" {
		t.Fatalf("完整端点不应再拼路径，实际 %s", gotPath)
	}
	u, _ := url.Parse(s.ICPBase())
	if u.Host == "" {
		t.Fatalf("ICPBase 解析失败: %q", s.ICPBase())
	}
}
