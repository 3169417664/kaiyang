// Package reconmap 是资产测绘 API（FOFA / 奇安信 Hunter / 360 Quake）的服务端
// 查询层。
//
// 为什么必须在服务端做：API key 一旦进到 Agent 的 Bash 子进程环境里，任何一条
// 命令都能把它读走（agent/provider.go 的敏感环境清洗机制正是为此），也会顺着
// 工具输出进模型上下文。这里把 key 只留在平台进程内存里，Agent 只看到查询结果。
//
// 三个平台协议差异很大，但对外统一成 Env（一次查询）与 Hit（一条资产）：
//   - FOFA  ：GET /api/v1/search/all，查询串 base64 后放 qbase64
//   - Hunter：GET /openApi/search，查询串 base64url，结果还有积分/剩余额度字段
//   - Quake ：POST /api/v3/search/quake_service，X-QuakeToken 头，DSL 原样传
//
// 错误一律带平台名与状态码，不吞、不改写成「无结果」——「没查到」和「没权限」
// 对操作员是完全不同的结论。
package reconmap

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

// Provider 是资产测绘平台标识。
type Provider string

const (
	ProviderFOFA   Provider = "fofa"
	ProviderHunter Provider = "hunter"
	ProviderQuake  Provider = "quake"
	// ProviderICP 是综合备案查询（网站/APP/小程序）。接口协议与 FOFA/Hunter/Quake
	// 不同，走 SearchICP；Base 可覆盖服务端点。
	ProviderICP Provider = "icp"
)

// Credential 是某个平台的凭据。FOFA 需要 email+key，其余只要 key。
// Base 仅对可自定义端点的平台（icp）生效，留空用 defaultBases。
type Credential struct {
	Provider Provider
	Email    string
	Key      string
	Base     string
}

// Hit 是一条资产命中，三个平台的字段取并集，缺的留空。
type Hit struct {
	Provider  string `json:"provider"`
	Host      string `json:"host,omitempty"`
	IP        string `json:"ip,omitempty"`
	Port      int    `json:"port,omitempty"`
	Protocol  string `json:"protocol,omitempty"`
	Domain    string `json:"domain,omitempty"`
	Title     string `json:"title,omitempty"`
	Product   string `json:"product,omitempty"`
	Server    string `json:"server,omitempty"`
	UpdatedAt string `json:"updated_at,omitempty"`
	// Raw 只保留一行的原始片段，便于判断平台真正返回了什么；完整响应不落上下文。
	Raw string `json:"raw,omitempty"`
}

// Result 是一次查询的汇总。
type Result struct {
	Provider string `json:"provider"`
	Total    int    `json:"total"`
	Hits     []Hit  `json:"hits"`
	// Quota 是平台返回的额度信息（Hunter/Quake 有，FOFA 无），原样给操作员看。
	Quota string `json:"quota,omitempty"`
}

// ErrNoKey 表示该平台还没在平台侧配置凭据。
var ErrNoKey = errors.New("未配置该平台的 API key")

// Searcher 是三个平台的统一入口。
type Searcher struct {
	http  *http.Client
	creds map[Provider]Credential
	// base 允许测试/私有部署覆盖平台端点（默认见 defaultBases）。
	base map[Provider]string
}

// defaultBases 是三个平台的官方端点。
var defaultBases = map[Provider]string{
	ProviderFOFA:   "https://fofa.info",
	ProviderHunter: "https://hunter.qianxin.com",
	ProviderQuake:  "https://quake.360.net",
	ProviderICP:    DefaultICPBase,
}

// New 构造 Searcher；creds 里没有的平台调用时返回 ErrNoKey。
func New(creds []Credential) *Searcher {
	m := map[Provider]Credential{}
	for _, c := range creds {
		if strings.TrimSpace(c.Key) != "" {
			m[c.Provider] = c
		}
	}
	return &Searcher{
		http: &http.Client{
			Timeout: 30 * time.Second,
			Transport: &http.Transport{
				// 资产测绘 API 都走公网 HTTPS，证书链由系统根证书校验；
				// 需要过平台出口代理时由调用方给的 client 覆盖（见 WithClient）。
				Proxy: http.ProxyFromEnvironment,
			},
		},
		creds: m,
		base:  map[Provider]string{},
	}
}

// WithBaseURL 覆盖某平台的端点（测试与私有化部署用）。
func (s *Searcher) WithBaseURL(p Provider, base string) *Searcher {
	if strings.TrimSpace(base) != "" {
		s.base[p] = strings.TrimRight(base, "/")
	}
	return s
}

func (s *Searcher) baseURL(p Provider) string {
	if b, ok := s.base[p]; ok && b != "" {
		return strings.TrimRight(b, "/")
	}
	if c, ok := s.creds[p]; ok && strings.TrimSpace(c.Base) != "" {
		return strings.TrimRight(strings.TrimSpace(c.Base), "/")
	}
	return defaultBases[p]
}

// WithClient 覆盖底层 HTTP 客户端（平台出口代理/超时）。
func (s *Searcher) WithClient(c *http.Client) *Searcher {
	if c != nil {
		s.http = c
	}
	return s
}

// Has 报告某平台是否已配置凭据。
func (s *Searcher) Has(p Provider) bool { _, ok := s.creds[p]; return ok }

// Providers 返回已配置的平台，供 UI/工具描述展示。
func (s *Searcher) Providers() []string {
	out := []string{}
	for _, p := range []Provider{ProviderFOFA, ProviderHunter, ProviderQuake, ProviderICP} {
		if s.Has(p) {
			out = append(out, string(p))
		}
	}
	return out
}

// Search 按平台分发查询。
func (s *Searcher) Search(ctx context.Context, p Provider, query string, limit int) (*Result, error) {
	query = strings.TrimSpace(query)
	if query == "" {
		return nil, errors.New("查询串不能为空")
	}
	if limit <= 0 {
		limit = 20
	}
	if limit > 100 {
		limit = 100
	}
	c, ok := s.creds[p]
	if !ok {
		return nil, fmt.Errorf("%s: %w", p, ErrNoKey)
	}
	switch p {
	case ProviderFOFA:
		return s.searchFOFA(ctx, c, query, limit)
	case ProviderHunter:
		return s.searchHunter(ctx, c, query, limit)
	case ProviderQuake:
		return s.searchQuake(ctx, c, query, limit)
	}
	return nil, fmt.Errorf("不支持的平台 %q（支持 fofa/hunter/quake）", p)
}

func (s *Searcher) doJSON(ctx context.Context, req *http.Request, out any) (int, []byte, error) {
	resp, err := s.http.Do(req.WithContext(ctx))
	if err != nil {
		return 0, nil, err
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, 8<<20))
	if err != nil {
		return resp.StatusCode, nil, err
	}
	if err := json.Unmarshal(body, out); err != nil {
		return resp.StatusCode, body, fmt.Errorf("响应不是预期 JSON（HTTP %d）: %s", resp.StatusCode, excerpt(body))
	}
	return resp.StatusCode, body, nil
}

func excerpt(b []byte) string {
	s := strings.TrimSpace(string(b))
	if len(s) > 200 {
		return s[:200] + "…"
	}
	return s
}

// ---------------- FOFA ----------------

type fofaResp struct {
	Error   bool       `json:"error"`
	ErrMsg  string     `json:"errmsg"`
	Size    int        `json:"size"`
	Results [][]string `json:"results"`
}

// searchFOFA 调 /api/v1/search/all。字段顺序跟 fields 参数走：
// host,ip,port,protocol,domain,title,server。
func (s *Searcher) searchFOFA(ctx context.Context, c Credential, query string, limit int) (*Result, error) {
	const fields = "host,ip,port,protocol,domain,title,server"
	q := base64.StdEncoding.EncodeToString([]byte(query))
	u := s.baseURL(ProviderFOFA) + "/api/v1/search/all?" + url.Values{
		"email":   {c.Email},
		"key":     {c.Key},
		"qbase64": {q},
		"fields":  {fields},
		"size":    {strconv.Itoa(limit)},
	}.Encode()
	req, err := http.NewRequest(http.MethodGet, u, nil)
	if err != nil {
		return nil, err
	}
	var r fofaResp
	code, raw, err := s.doJSON(ctx, req, &r)
	if err != nil {
		return nil, fmt.Errorf("fofa: %w", err)
	}
	if code != 200 || r.Error {
		msg := r.ErrMsg
		if msg == "" {
			msg = excerpt(raw)
		}
		return nil, fmt.Errorf("fofa 查询失败（HTTP %d）: %s", code, msg)
	}
	out := &Result{Provider: "fofa", Total: r.Size, Hits: make([]Hit, 0, len(r.Results))}
	for _, row := range r.Results {
		cell := func(i int) string {
			if i < len(row) {
				return row[i]
			}
			return ""
		}
		h := Hit{Provider: "fofa", Host: cell(0), IP: cell(1), Protocol: cell(3),
			Domain: cell(4), Title: cell(5), Server: cell(6)}
		if p, err := strconv.Atoi(cell(2)); err == nil {
			h.Port = p
		}
		out.Hits = append(out.Hits, h)
	}
	return out, nil
}

// ---------------- Hunter ----------------

type hunterResp struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
	Data    struct {
		Total     int `json:"total"`
		RestQuota int `json:"rest_quota"`
		Arr       []struct {
			URL       string   `json:"url"`
			IP        string   `json:"ip"`
			Port      int      `json:"port"`
			Domain    string   `json:"domain"`
			WebTitle  string   `json:"web_title"`
			Component []string `json:"component"`
			Protocol  string   `json:"protocol"`
			UpdatedAt string   `json:"updated_at"`
		} `json:"arr"`
	} `json:"data"`
}

// searchHunter 调 /openApi/search。查询串必须 base64url 且 **不带 padding**。
func (s *Searcher) searchHunter(ctx context.Context, c Credential, query string, limit int) (*Result, error) {
	pageSize := limit
	if pageSize > 100 {
		pageSize = 100
	}
	q := base64.RawURLEncoding.EncodeToString([]byte(query))
	u := s.baseURL(ProviderHunter) + "/openApi/search?" + url.Values{
		"api-key":    {c.Key},
		"search":     {q},
		"page":       {"1"},
		"page_size":  {strconv.Itoa(pageSize)},
		"is_web":     {"3"},
		"start_time": {time.Now().AddDate(0, -12, 0).Format("2006-01-02")},
		"end_time":   {time.Now().Format("2006-01-02")},
	}.Encode()
	req, err := http.NewRequest(http.MethodGet, u, nil)
	if err != nil {
		return nil, err
	}
	var r hunterResp
	code, raw, err := s.doJSON(ctx, req, &r)
	if err != nil {
		return nil, fmt.Errorf("hunter: %w", err)
	}
	if code != 200 || r.Code != 200 {
		return nil, fmt.Errorf("hunter 查询失败（HTTP %d / code %d）: %s", code, r.Code, firstNonEmpty(r.Message, excerpt(raw)))
	}
	out := &Result{Provider: "hunter", Total: r.Data.Total, Hits: make([]Hit, 0, len(r.Data.Arr))}
	if r.Data.RestQuota > 0 {
		out.Quota = fmt.Sprintf("剩余积分 %d", r.Data.RestQuota)
	}
	for _, a := range r.Data.Arr {
		out.Hits = append(out.Hits, Hit{
			Provider: "hunter", Host: a.URL, IP: a.IP, Port: a.Port, Domain: a.Domain,
			Title: a.WebTitle, Product: strings.Join(a.Component, ","), Protocol: a.Protocol,
			UpdatedAt: a.UpdatedAt,
		})
	}
	return out, nil
}

// ---------------- Quake ----------------

type quakeResp struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
	Data    []struct {
		IP        string `json:"ip"`
		Port      int    `json:"port"`
		Hostname  string `json:"hostname"`
		Domain    string `json:"domain"`
		Transport string `json:"transport"`
		Service   struct {
			Name string `json:"name"`
			HTTP struct {
				Title  string `json:"title"`
				Server string `json:"server"`
			} `json:"http"`
		} `json:"service"`
		Time string `json:"time"`
	} `json:"data"`
	Meta struct {
		Pagination struct {
			Total int `json:"total"`
		} `json:"pagination"`
	} `json:"meta"`
}

// searchQuake 调 /api/v3/search/quake_service（POST + X-QuakeToken）。
func (s *Searcher) searchQuake(ctx context.Context, c Credential, query string, limit int) (*Result, error) {
	payload, _ := json.Marshal(map[string]any{
		"query":        query,
		"start":        0,
		"size":         limit,
		"ignore_cache": false,
	})
	req, err := http.NewRequest(http.MethodPost, s.baseURL(ProviderQuake)+"/api/v3/search/quake_service", strings.NewReader(string(payload)))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-QuakeToken", c.Key)
	var r quakeResp
	code, raw, err := s.doJSON(ctx, req, &r)
	if err != nil {
		return nil, fmt.Errorf("quake: %w", err)
	}
	if code != 200 || r.Code != 0 {
		return nil, fmt.Errorf("quake 查询失败（HTTP %d / code %d）: %s", code, r.Code, firstNonEmpty(r.Message, excerpt(raw)))
	}
	out := &Result{Provider: "quake", Total: r.Meta.Pagination.Total, Hits: make([]Hit, 0, len(r.Data))}
	for _, d := range r.Data {
		out.Hits = append(out.Hits, Hit{
			Provider: "quake", Host: d.Hostname, IP: d.IP, Port: d.Port, Domain: d.Domain,
			Protocol: firstNonEmpty(d.Service.Name, d.Transport),
			Title:    d.Service.HTTP.Title, Server: d.Service.HTTP.Server, UpdatedAt: d.Time,
		})
	}
	return out, nil
}

func firstNonEmpty(v ...string) string {
	for _, s := range v {
		if strings.TrimSpace(s) != "" {
			return s
		}
	}
	return ""
}
