package reconmap

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
)

// 综合备案查询（issue #83）：按企业名 / 域名 / 备案号查询工信部备案关联的
// 网站、APP、小程序。默认三类全查（web/app/mapp），避免资产收集只收域名、
// 漏掉移动端与小程序资产。
//
// 协议对齐镜芯 API（https://api2.wer.plus/api/icpbv）：
//
//	GET ?key=...&t=<关键词>&pagesize=10&page=1&apptype=web|app|mapp
//	返回 {"code":200,"msg":"...","data":{"list":[...],"total":..,"pages":..}}
//
// 数据源可在「系统配置 → 资产测绘 API」配置 key 与 base（兼容自建/镜像）。
const (
	// DefaultICPBase 是综合备案查询默认服务端点（不含 /api/icpbv）。
	DefaultICPBase = "https://api2.wer.plus"
	icpEndpoint    = "/api/icpbv"
	icpDefaultMax  = 30
	icpMaxLimit    = 100
	icpPageSize    = 10
	icpMaxPages    = 10
)

// ICPType* 是综合备案查询的三类资产。
const (
	ICPTypeWeb  = "web"
	ICPTypeApp  = "app"
	ICPTypeMini = "mapp"
)

// ICPHit 是综合备案查询的一条结果（字段按 网站/APP/小程序 取并集，缺的留空）。
type ICPHit struct {
	Type        string `json:"type"` // web | app | mapp
	Name        string `json:"name,omitempty"`
	Domain      string `json:"domain,omitempty"`
	UnitName    string `json:"unit_name,omitempty"`
	ICP         string `json:"icp,omitempty"`
	ServiceName string `json:"service_name,omitempty"`
	ServiceType string `json:"service_type,omitempty"`
	Version     string `json:"version,omitempty"`
	BundleID    string `json:"bundle_id,omitempty"`
	UpdateTime  string `json:"update_time,omitempty"`
	Description string `json:"description,omitempty"`
	// Raw 保留一条原始记录（截断），用于核对平台原始字段，不整包回灌上下文。
	Raw string `json:"raw,omitempty"`
}

// ICPResult 是一次综合备案查询的汇总。
type ICPResult struct {
	Provider string   `json:"provider"`
	Keyword  string   `json:"keyword"`
	Types    []string `json:"types"`
	Hits     []ICPHit `json:"hits"`
	// Errors 是部分类型查询失败的摘要；全部类型失败时直接返回 error。
	Errors []string `json:"errors,omitempty"`
}

// HasICP 报告是否配置了综合备案查询 key。
func (s *Searcher) HasICP() bool {
	c, ok := s.creds[ProviderICP]
	return ok && strings.TrimSpace(c.Key) != ""
}

// ICPBase 返回当前生效的综合备案查询服务端点（供状态接口展示）。
func (s *Searcher) ICPBase() string {
	return s.baseURL(ProviderICP)
}

// NormalizeICPTypes 规范化查询类型：空=默认三类全查；去重、只接受 web/app/mapp。
func NormalizeICPTypes(in []string) ([]string, error) {
	if len(in) == 0 {
		return []string{ICPTypeWeb, ICPTypeApp, ICPTypeMini}, nil
	}
	seen := map[string]bool{}
	out := make([]string, 0, len(in))
	for _, raw := range in {
		for _, part := range strings.FieldsFunc(raw, func(r rune) bool {
			return r == ',' || r == '，' || r == '/' || r == '|' || r == ' ' || r == '\t'
		}) {
			p := strings.ToLower(strings.TrimSpace(part))
			if p == "" {
				continue
			}
			switch p {
			case "miniprogram", "mini_program", "小程序":
				p = ICPTypeMini
			case "应用", "android", "ios":
				p = ICPTypeApp
			case "site", "website", "网站", "domain":
				p = ICPTypeWeb
			}
			switch p {
			case ICPTypeWeb, ICPTypeApp, ICPTypeMini:
			default:
				return nil, fmt.Errorf("不支持的类型 %q（支持 web/app/mapp）", part)
			}
			if !seen[p] {
				seen[p] = true
				out = append(out, p)
			}
		}
	}
	if len(out) == 0 {
		return []string{ICPTypeWeb, ICPTypeApp, ICPTypeMini}, nil
	}
	return out, nil
}

func (s *Searcher) icpURL() string {
	base := s.baseURL(ProviderICP)
	if strings.HasSuffix(base, "/api/icpb") || strings.HasSuffix(base, "/api/icpbv") {
		return base
	}
	return base + icpEndpoint
}

type icpEnvelope struct {
	Code int             `json:"code"`
	Msg  string          `json:"msg"`
	Data json.RawMessage `json:"data"`
}

type icpData struct {
	List        []json.RawMessage `json:"list"`
	Total       int               `json:"total"`
	Pages       int               `json:"pages"`
	Page        int               `json:"page"`
	PageSize    int               `json:"pageSize"`
	HasNextPage *bool             `json:"hasNextPage"`
}

// SearchICP 按关键词查询综合备案信息。
// types 为空 = 默认 web/app/mapp 三类全查；limit 默认 30、上限 100（跨类型去重后总数）。
func (s *Searcher) SearchICP(ctx context.Context, keyword string, types []string, limit int) (*ICPResult, error) {
	keyword = strings.TrimSpace(keyword)
	if keyword == "" {
		return nil, errors.New("查询关键词不能为空（企业名/域名/备案号）")
	}
	c, ok := s.creds[ProviderICP]
	if !ok || strings.TrimSpace(c.Key) == "" {
		return nil, fmt.Errorf("icp: %w", ErrNoKey)
	}
	normTypes, err := NormalizeICPTypes(types)
	if err != nil {
		return nil, err
	}
	if limit <= 0 {
		limit = icpDefaultMax
	}
	if limit > icpMaxLimit {
		limit = icpMaxLimit
	}

	res := &ICPResult{Provider: string(ProviderICP), Keyword: keyword, Types: normTypes, Hits: []ICPHit{}}
	seen := map[string]bool{}
	var allErrs []string
	okTypes := 0
	endpoint := s.icpURL()

	for _, typ := range normTypes {
		typOK := false
		for page := 1; page <= icpMaxPages && len(res.Hits) < limit; page++ {
			u := endpoint + "?" + url.Values{
				"key":      {c.Key},
				"t":        {keyword},
				"pagesize": {strconv.Itoa(icpPageSize)},
				"page":     {strconv.Itoa(page)},
				"apptype":  {typ},
			}.Encode()
			req, err := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
			if err != nil {
				return nil, err
			}
			req.Header.Set("Accept", "application/json")
			req.Header.Set("User-Agent", "kaiyang-recon/1.0")

			resp, err := s.http.Do(req)
			if err != nil {
				allErrs = append(allErrs, typ+": "+err.Error())
				break
			}
			body, readErr := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
			_ = resp.Body.Close()
			if readErr != nil {
				allErrs = append(allErrs, typ+": "+readErr.Error())
				break
			}
			if resp.StatusCode != http.StatusOK {
				allErrs = append(allErrs, fmt.Sprintf("%s: HTTP %d: %s", typ, resp.StatusCode, excerpt(body)))
				break
			}
			var env icpEnvelope
			if err := json.Unmarshal(body, &env); err != nil {
				allErrs = append(allErrs, fmt.Sprintf("%s: 响应不是 JSON: %s", typ, excerpt(body)))
				break
			}
			if env.Code != 0 && env.Code != http.StatusOK {
				msg := strings.TrimSpace(env.Msg)
				if msg == "" {
					msg = excerpt(body)
				}
				allErrs = append(allErrs, fmt.Sprintf("%s: code=%d: %s", typ, env.Code, msg))
				break
			}
			var data icpData
			if len(bytes.TrimSpace(env.Data)) > 0 && string(bytes.TrimSpace(env.Data)) != "null" {
				if err := json.Unmarshal(env.Data, &data); err != nil {
					allErrs = append(allErrs, fmt.Sprintf("%s: 解析 data 失败: %v", typ, err))
					break
				}
			}
			if len(data.List) == 0 {
				typOK = true
				break
			}
			added := 0
			for _, rawItem := range data.List {
				if len(res.Hits) >= limit {
					break
				}
				hit := parseICPHit(typ, rawItem)
				if hit.Name == "" && hit.Domain == "" && hit.BundleID == "" {
					continue
				}
				key := strings.Join([]string{hit.Type, hit.Name, hit.Domain, hit.BundleID}, "\x00")
				if seen[key] {
					continue
				}
				seen[key] = true
				res.Hits = append(res.Hits, hit)
				added++
			}
			typOK = true
			if added == 0 || !icpHasNext(data, page, icpPageSize) {
				break
			}
		}
		if typOK {
			okTypes++
		}
	}

	if okTypes == 0 && len(allErrs) > 0 {
		return nil, errors.New(strings.Join(allErrs, "; "))
	}
	if len(allErrs) > 0 {
		res.Errors = allErrs
	}
	return res, nil
}

func icpHasNext(d icpData, page, reqSize int) bool {
	if d.HasNextPage != nil {
		return *d.HasNextPage
	}
	if d.Pages > 0 {
		return page < d.Pages
	}
	if d.Total > 0 {
		ps := d.PageSize
		if ps <= 0 {
			ps = reqSize
		}
		return page*ps < d.Total
	}
	return len(d.List) >= reqSize
}

func parseICPHit(typ string, raw json.RawMessage) ICPHit {
	var m map[string]any
	_ = json.Unmarshal(raw, &m)
	if m == nil {
		return ICPHit{Type: typ}
	}
	get := func(keys ...string) string {
		for _, k := range keys {
			if v, ok := m[k]; ok {
				if s := anyToString(v); s != "" {
					return s
				}
			}
		}
		return ""
	}
	hit := ICPHit{
		Type:        typ,
		UnitName:    get("unitName", "unit_name", "companyName", "entityName", "mainUnitName", "subjectName"),
		ICP:         get("serviceLicence", "serviceLicenceNo", "serviceLicenceNumber", "icp", "icpNumber", "icpCode", "license", "recordNumber", "recordNo", "beian"),
		ServiceName: get("serviceName", "service_name", "webName", "websiteName", "siteName", "appName", "miniProgramName", "name", "title"),
		ServiceType: get("serviceType", "service_type", "appType", "category", "type", "natureName", "serviceCategory"),
		Version:     get("version", "appVersion", "currentVersion", "serviceVersion"),
		BundleID:    get("bundleId", "bundle_id", "bundleID", "appId", "appid", "appID", "packageName", "package_name", "miniProgramAppId", "originalId", "appKey"),
		UpdateTime:  get("updateRecordTime", "updateTime", "update_time", "auditTime", "createTime", "updatedAt"),
		Description: get("description", "desc", "summary", "intro", "introduction", "remark"),
		Raw:         compactExcerpt(raw, 400),
	}
	domain := get("domain", "domainName", "websiteDomain", "webDomain", "url", "link")
	domain = normalizeDomain(domain)
	hit.Domain = domain
	switch typ {
	case ICPTypeWeb:
		if domain != "" {
			hit.Name = domain
		}
		if hit.Name == "" {
			hit.Name = hit.ServiceName
		}
		if hit.ServiceName == "" {
			hit.ServiceName = hit.Name
		}
	case ICPTypeApp, ICPTypeMini:
		hit.Name = firstNonEmpty(hit.ServiceName, hit.Domain, hit.BundleID)
		if hit.ServiceType == "" {
			if typ == ICPTypeMini {
				hit.ServiceType = "小程序"
			} else {
				hit.ServiceType = "APP"
			}
		}
	default:
		hit.Name = firstNonEmpty(hit.Name, hit.Domain, hit.BundleID)
	}
	return hit
}

func anyToString(v any) string {
	switch x := v.(type) {
	case string:
		return strings.TrimSpace(x)
	case float64:
		if x == float64(int64(x)) {
			return strconv.FormatInt(int64(x), 10)
		}
		return strconv.FormatFloat(x, 'f', -1, 64)
	case bool:
		if x {
			return "true"
		}
		return ""
	case []any:
		parts := make([]string, 0, len(x))
		for _, it := range x {
			if s := anyToString(it); s != "" {
				parts = append(parts, s)
			}
		}
		return strings.Join(parts, ",")
	case map[string]any:
		b, _ := json.Marshal(x)
		return string(b)
	default:
		return ""
	}
}

func normalizeDomain(raw string) string {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return ""
	}
	if strings.Contains(raw, "://") {
		if u, err := url.Parse(raw); err == nil && u.Hostname() != "" {
			return strings.ToLower(u.Hostname())
		}
	}
	raw = strings.TrimPrefix(raw, "//")
	if i := strings.IndexAny(raw, "/?#"); i >= 0 {
		raw = raw[:i]
	}
	if h, _, ok := strings.Cut(raw, ":"); ok && !strings.Contains(h, ":") && !strings.Contains(raw, "]") {
		// host:port（IPv6 含多个冒号，不在这里截断）
		if netIP := strings.Count(h, "."); netIP == 3 || strings.Contains(h, ".") {
			raw = h
		}
	}
	return strings.ToLower(strings.TrimSuffix(raw, "."))
}

func compactExcerpt(raw []byte, max int) string {
	var buf bytes.Buffer
	if err := json.Compact(&buf, raw); err != nil {
		buf.Write(raw)
	}
	s := strings.TrimSpace(buf.String())
	r := []rune(s)
	if len(r) > max {
		return string(r[:max]) + "…"
	}
	return s
}
