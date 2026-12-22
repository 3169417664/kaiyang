package server

import (
	"context"
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/3169417664/kaiyang/agent"
	"github.com/3169417664/kaiyang/db"
	"github.com/3169417664/kaiyang/reconmap"
)

// 资产测绘 API 凭据（FOFA / Hunter / Quake）。
//
// 设计取舍：
//   - key 只存 settings 表，接口**永不回传原文**，只回 has_key——回显一个尾号
//     也算泄漏（key 往往能直接换额度/查内部资产）。
//   - Agent 拿不到 key：env 清洗已把 *_KEY 从子进程剔掉，这里再提供
//     asset_map_search 工具，由平台进程代查。查询结果里也不含 key。
//   - 明文入库与其它平台凭据（LLM key、MCP env）一致；如果要更严的静态加密，
//     应统一在 vault 做，而不是只对这三个字段特殊化。
const (
	settingReconFOFAEmail = "recon_fofa_email"
	settingReconFOFAKey   = "recon_fofa_key"
	settingReconHunterKey = "recon_hunter_key"
	settingReconQuakeKey  = "recon_quake_key"
	// 综合备案查询（issue #83）：按企业名/域名/备案号查网站、APP、小程序。
	settingReconICPKey  = "recon_icp_key"
	settingReconICPBase = "recon_icp_base"
)

// reconCredentials 从 settings 读出已配置的凭据（key 为空的不返回）。
func (s *Server) reconCredentials() []reconmap.Credential {
	pg := s.m.pg
	if pg == nil {
		return nil
	}
	get := func(k string) string { v, _, _ := pg.GetSetting(k); return strings.TrimSpace(v) }
	var out []reconmap.Credential
	if k := get(settingReconFOFAKey); k != "" {
		out = append(out, reconmap.Credential{Provider: reconmap.ProviderFOFA, Email: get(settingReconFOFAEmail), Key: k})
	}
	if k := get(settingReconHunterKey); k != "" {
		out = append(out, reconmap.Credential{Provider: reconmap.ProviderHunter, Key: k})
	}
	if k := get(settingReconQuakeKey); k != "" {
		out = append(out, reconmap.Credential{Provider: reconmap.ProviderQuake, Key: k})
	}
	if k := get(settingReconICPKey); k != "" {
		out = append(out, reconmap.Credential{Provider: reconmap.ProviderICP, Key: k, Base: get(settingReconICPBase)})
	}
	return out
}

// effectiveICPBase 返回生效的综合备案查询服务端点（设置留空 = 默认端点）。
func (s *Server) effectiveICPBase(pg *db.DB) string {
	if pg != nil {
		if v, _, _ := pg.GetSetting(settingReconICPBase); strings.TrimSpace(v) != "" {
			return strings.TrimSpace(v)
		}
	}
	return reconmap.DefaultICPBase
}

// reconSearcher 构造查询器；没有配置任何凭据时返回 nil（工具据此报明确错误）。
func (s *Server) reconSearcher() *reconmap.Searcher {
	creds := s.reconCredentials()
	if len(creds) == 0 {
		return nil
	}
	return reconmap.New(creds)
}

// GET /api/recon-keys
func (s *Server) getReconKeys(w http.ResponseWriter, r *http.Request) {
	pg := s.m.pg
	if pg == nil {
		writeErr(w, http.StatusServiceUnavailable, "database unavailable")
		return
	}
	has := func(k string) bool { v, _, _ := pg.GetSetting(k); return strings.TrimSpace(v) != "" }
	fofaEmail, _, _ := pg.GetSetting(settingReconFOFAEmail)
	writeJSON(w, http.StatusOK, map[string]any{
		"fofa": map[string]any{
			"email":   strings.TrimSpace(fofaEmail),
			"has_key": has(settingReconFOFAKey),
		},
		"hunter": map[string]any{"has_key": has(settingReconHunterKey)},
		"quake":  map[string]any{"has_key": has(settingReconQuakeKey)},
		"icp": map[string]any{
			"has_key":  has(settingReconICPKey),
			"base_url": s.effectiveICPBase(pg),
		},
	})
}

// PUT /api/recon-keys
//
// 语义：字段缺省 = 保留原值；显式空串 = 清空；传 maskedKeyPlaceholder = 保留。
// 这样前端拿到的永远是掩码态，回存时不会把真 key 覆盖成星号。
const maskedKeyPlaceholder = "__masked__"

func (s *Server) putReconKeys(w http.ResponseWriter, r *http.Request) {
	pg := s.m.pg
	if pg == nil {
		writeErr(w, http.StatusServiceUnavailable, "database unavailable")
		return
	}
	var req struct {
		FOFAEmail *string `json:"fofa_email"`
		FOFAKey   *string `json:"fofa_key"`
		HunterKey *string `json:"hunter_key"`
		QuakeKey  *string `json:"quake_key"`
		ICPKey    *string `json:"icp_key"`
		ICPBase   *string `json:"icp_base"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	}
	if req.ICPBase != nil {
		base := strings.TrimRight(strings.TrimSpace(*req.ICPBase), "/")
		if base != "" {
			u, err := url.Parse(base)
			if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
				writeErr(w, http.StatusBadRequest, "综合备案查询 API 地址必须是 http(s):// 开头的完整 URL")
				return
			}
		}
		req.ICPBase = &base
	}
	set := func(key string, v *string) error {
		if v == nil {
			return nil
		}
		val := strings.TrimSpace(*v)
		if strings.HasPrefix(val, maskedKeyPlaceholder) {
			return nil // 掩码回存：保留原值
		}
		return pg.SetSetting(key, val)
	}
	for _, it := range []struct {
		k string
		v *string
	}{
		{settingReconFOFAEmail, req.FOFAEmail},
		{settingReconFOFAKey, req.FOFAKey},
		{settingReconHunterKey, req.HunterKey},
		{settingReconQuakeKey, req.QuakeKey},
		{settingReconICPKey, req.ICPKey},
		{settingReconICPBase, req.ICPBase},
	} {
		if err := set(it.k, it.v); err != nil {
			writeErr(w, http.StatusInternalServerError, err.Error())
			return
		}
	}
	pg.RecordAudit(auditActor(r), "config", "recon_keys_update", "success", clientIP(r),
		"更新资产测绘 API 凭据", nil)
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

// POST /api/recon-keys/test  {provider:"fofa"}
//
// 用一条最小查询验证 key 是否可用。FOFA 用 domain="example.com"；Hunter/Quake
// 用同一条 DSL（Hunter 的语法与 FOFA 接近，Quake 需要它自己的 DSL，所以三个平台
// 各用各的最省额度写法）。
func (s *Server) testReconKey(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Provider string `json:"provider"`
		Keyword  string `json:"keyword"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	}
	search := s.reconSearcher()
	if search == nil {
		writeErr(w, http.StatusBadRequest, "尚未配置任何资产测绘 API key")
		return
	}
	p := reconmap.Provider(strings.ToLower(strings.TrimSpace(req.Provider)))
	if p == reconmap.ProviderICP {
		if !search.HasICP() {
			writeErr(w, http.StatusBadRequest, "icp 尚未配置 key")
			return
		}
		kw := strings.TrimSpace(req.Keyword)
		if kw == "" {
			kw = "小米科技"
		}
		ctx, cancel := context.WithTimeout(r.Context(), 25*time.Second)
		defer cancel()
		res, err := search.SearchICP(ctx, kw, []string{reconmap.ICPTypeWeb}, 1)
		if err != nil {
			writeJSON(w, http.StatusOK, map[string]any{"ok": false, "message": err.Error()})
			return
		}
		msg := fmt.Sprintf("可用，综合备案查询返回 %d 条", len(res.Hits))
		if len(res.Errors) > 0 {
			msg += "（部分错误：" + strings.Join(res.Errors, "; ") + "）"
		}
		writeJSON(w, http.StatusOK, map[string]any{"ok": true, "message": msg})
		return
	}
	q := map[reconmap.Provider]string{
		reconmap.ProviderFOFA:   `domain="example.com"`,
		reconmap.ProviderHunter: `domain="example.com"`,
		reconmap.ProviderQuake:  `domain: "example.com"`,
	}[p]
	if q == "" {
		writeErr(w, http.StatusBadRequest, "provider 必须是 fofa/hunter/quake/icp")
		return
	}
	if !search.Has(p) {
		writeErr(w, http.StatusBadRequest, string(p)+" 尚未配置 key")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
	defer cancel()
	res, err := search.Search(ctx, p, q, 1)
	if err != nil {
		writeJSON(w, http.StatusOK, map[string]any{"ok": false, "message": err.Error()})
		return
	}
	msg := fmt.Sprintf("可用，测试查询返回 %d 条", len(res.Hits))
	if res.Quota != "" {
		msg += "（" + res.Quota + "）"
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "message": msg})
}

// registerReconTool 把 asset_map_search 接进 Agent 工具集。
//
// 与 session 运行时同一套注入方式：进程级 resolver，工具层只做参数校验与结果
// 裁剪，凭据与 HTTP 调用都留在 server 侧。
func (s *Server) registerReconTool() {
	if s.m == nil || s.m.pg == nil {
		return
	}
	platforms := []string{}
	if search := s.reconSearcher(); search != nil {
		platforms = search.Providers()
	}
	agent.SetAssetMapSearcher(func(ctx context.Context, provider, query string, limit int) (string, error) {
		search := s.reconSearcher()
		if search == nil {
			return "", reconmap.ErrNoKey
		}
		res, err := search.Search(ctx, reconmap.Provider(provider), query, limit)
		if err != nil {
			return "", err
		}
		b, err := json.Marshal(res)
		return string(b), err
	})
	agent.SetICPFilingSearcher(func(ctx context.Context, keyword string, types []string, limit int) (string, error) {
		search := s.reconSearcher()
		if search == nil {
			return "", reconmap.ErrNoKey
		}
		res, err := search.SearchICP(ctx, keyword, types, limit)
		if err != nil {
			return "", err
		}
		b, err := json.Marshal(res)
		return string(b), err
	})
	log.Printf("[reconmap] 资产测绘工具已接入（已配置平台: %v）", platforms)
}
