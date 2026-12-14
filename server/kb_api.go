package server

import (
	"net/http"

	"github.com/3169417664/kaiyang/kb"
)

// GET /api/kb
//
// 内置武器库状态：A 轨四库条数 + 一行摘要。给「系统 → 工具/知识库」页和排障用。
// 只读、不含任何目标数据；权限跟随 knowledge:read（viewer 可见）。
//
// B 轨（CVE×CPE/OSV 大库）本移植未引入——KAIYANG 的漏洞情报走在线同步
// （vulnintel），离线大库属于另一套分发问题，不在这里假装有。
func (s *Server) getKBStatus(w http.ResponseWriter, r *http.Request) {
	st := kb.Stats_()
	writeJSON(w, http.StatusOK, map[string]any{
		"embedded": map[string]int{
			"weapons":  st.Weapons,
			"payloads": st.Payloads,
			"nuclei":   st.Nuclei,
			"msf":      st.MSF,
		},
		"summary": kb.Summary(),
	})
}
