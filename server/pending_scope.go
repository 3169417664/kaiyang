package server

// 未授权网段登记（pending_scope）的发现侧挂钩与审批 API。
// 移植自 ARTEX 0.4.8 的 server/pendingscope.go。
//
// 发现侧：recon 落库后把出当前 task_scope 的新 IP 按 /24（IPv4）、/48（IPv6）
// 聚合登记；upsert 幂等，重复侦察只累 hits。审批侧：GET 列表 + POST decide；
// approve 把网段写进 task_scope（source='manual'，guard 每次工具调用现查 scope，
// 批准即时生效），dismiss 只改状态。

import (
	"database/sql"
	"errors"
	"fmt"
	"log"
	"net"
	"net/http"
	"sort"
	"strings"

	"github.com/3169417664/kaiyang/db"
)

// cSegment24 把 IP 归一化成聚合网段：IPv4 → /24，IPv6 → /48，非法 → ""。
func cSegment24(ipStr string) string {
	ipStr = strings.TrimSpace(ipStr)
	if ipStr == "" {
		return ""
	}
	ip := net.ParseIP(ipStr)
	if ip == nil {
		return ""
	}
	if v4 := ip.To4(); v4 != nil {
		mask := net.CIDRMask(24, 32)
		return (&net.IPNet{IP: v4.Mask(mask), Mask: mask}).String()
	}
	mask := net.CIDRMask(48, 128)
	return (&net.IPNet{IP: ip.Mask(mask), Mask: mask}).String()
}

// isLocalIP 把回环 / 链路本地地址视为本机操作（不算出界），与 ARTEX guard 的
// AllowLocal 语义一致。
func isLocalIP(ip net.IP) bool {
	if ip == nil {
		return false
	}
	return ip.IsLoopback() || ip.IsLinkLocalUnicast() || ip.IsLinkLocalMulticast()
}

// ipCoveredByScope 判断 IP 是否落在任务已有的 ip/cidr scope 行内。
func ipCoveredByScope(rows []db.TaskScope, ip net.IP) bool {
	for _, sc := range rows {
		if sc.Kind != "ip" && sc.Kind != "cidr" {
			continue
		}
		if _, netw, err := net.ParseCIDR(sc.Net); err == nil && netw.Contains(ip) {
			return true
		}
	}
	return false
}

// RegisterPendingScopeForIPs 是给后续 recon 调用的发现侧入口：对每个 IP 过当前
// task_scope，ScopeOut 的按 /24、/48 聚合登记 pending_scope。任务没有任何 scope
// 规则（ScopeUnknown）或 IP 非法时跳过。返回本次首次登记的条目。
func (s *Server) RegisterPendingScopeForIPs(taskID int64, ips []string) ([]db.PendingScope, error) {
	as := s.m.Assets()
	if as == nil || taskID <= 0 || len(ips) == 0 {
		return nil, nil
	}
	rows, err := as.ListTaskScope(taskID)
	if err != nil {
		return nil, err
	}
	if len(rows) == 0 {
		return nil, nil // 未登记范围：保持现状语义，不产生待授权项
	}
	segExample := map[string]string{}
	for _, raw := range ips {
		ip := net.ParseIP(strings.TrimSpace(raw))
		if ip == nil || isLocalIP(ip) || ipCoveredByScope(rows, ip) {
			continue
		}
		seg := cSegment24(ip.String())
		if seg == "" {
			continue
		}
		if _, ok := segExample[seg]; !ok {
			segExample[seg] = ip.String()
		}
	}
	segs := make([]string, 0, len(segExample))
	for seg := range segExample {
		segs = append(segs, seg)
	}
	sort.Strings(segs)
	created := make([]db.PendingScope, 0, len(segs))
	for _, seg := range segs {
		isNew, uerr := as.UpsertPendingScope(taskID, "cidr", seg)
		if uerr != nil {
			log.Printf("[pendingscope] 任务 %d 登记 %s 失败: %v", taskID, seg, uerr)
			continue
		}
		if !isNew {
			continue
		}
		if p, gerr := as.GetPendingScopeByValue(taskID, "cidr", seg); gerr == nil {
			created = append(created, p)
		}
	}
	return created, nil
}

// GET /api/tasks/{id}/pending-scope — 待授权网段列表（默认只 pending，?all=1 含已决）。
func (s *Server) listPendingScope(w http.ResponseWriter, r *http.Request) {
	pg := s.pg(w)
	if pg == nil {
		return
	}
	taskID, ok := pathInt(r, "id")
	if !ok || taskID <= 0 {
		writeErr(w, http.StatusBadRequest, "id 非法")
		return
	}
	if t, err := pg.GetTask(taskID); err != nil || t == nil {
		writeErr(w, http.StatusNotFound, "task not found")
		return
	}
	as := s.m.Assets()
	if as == nil {
		writeErr(w, http.StatusServiceUnavailable, "asset store 未启用")
		return
	}
	items, err := as.ListPendingScope(taskID, r.URL.Query().Get("all") == "1")
	if err != nil {
		writeInternalError(w, "pending_scope", err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items})
}

// POST /api/pending-scope/{id}/decide {action:"approve"|"dismiss"} — 审批一条登记。
// approve 先把网段写进 task_scope(kind=cidr,source='manual') 再迁移状态；dismiss
// 只迁移状态。幂等：重复同一决定返回现状（200）；冲突决定返回 409。
func (s *Server) decidePendingScope(w http.ResponseWriter, r *http.Request) {
	as := s.m.Assets()
	if as == nil {
		writeErr(w, http.StatusServiceUnavailable, "asset store 未启用")
		return
	}
	id, ok := pathInt(r, "id")
	if !ok || id <= 0 {
		writeErr(w, http.StatusBadRequest, "id 非法")
		return
	}
	var body struct {
		Action string `json:"action"`
	}
	if !decodeJSON(w, r, &body, maxSmallJSONBodyBytes) {
		return
	}
	body.Action = strings.ToLower(strings.TrimSpace(body.Action))
	if body.Action != "approve" && body.Action != "dismiss" {
		writeErr(w, http.StatusBadRequest, "action 必须是 approve 或 dismiss")
		return
	}
	approve := body.Action == "approve"
	row, err := as.GetPendingScope(id)
	if errors.Is(err, sql.ErrNoRows) {
		writeErr(w, http.StatusNotFound, "pending_scope 条目不存在")
		return
	}
	if err != nil {
		writeInternalError(w, "pending_scope", err)
		return
	}
	desired := "dismissed"
	if approve {
		desired = "approved"
	}
	if row.Status != "pending" {
		if row.Status == desired {
			writeJSON(w, http.StatusOK, row) // 重复同一决定：幂等返回现状
			return
		}
		writeErr(w, http.StatusConflict, "条目已处置(status="+row.Status+")，冲突决定不予受理")
		return
	}
	if approve {
		if _, aerr := as.AddAgentScope(row.TaskID, row.Kind, row.Value,
			fmt.Sprintf("人工批准扩 scope(pending_scope #%d)", row.ID), "manual"); aerr != nil {
			writeErr(w, http.StatusBadRequest, "写入 task_scope 失败: "+aerr.Error())
			return
		}
	}
	row, err = as.DecidePendingScope(id, approve)
	if err != nil {
		writeInternalError(w, "pending_scope", err)
		return
	}
	writeJSON(w, http.StatusOK, row)
}

// POST /api/tasks/{id}/pending-scope/approve-all — 批准某任务全部 pending 条目。
func (s *Server) approveAllPendingScope(w http.ResponseWriter, r *http.Request) {
	pg := s.pg(w)
	if pg == nil {
		return
	}
	taskID, ok := pathInt(r, "id")
	if !ok || taskID <= 0 {
		writeErr(w, http.StatusBadRequest, "id 非法")
		return
	}
	if t, err := pg.GetTask(taskID); err != nil || t == nil {
		writeErr(w, http.StatusNotFound, "task not found")
		return
	}
	as := s.m.Assets()
	if as == nil {
		writeErr(w, http.StatusServiceUnavailable, "asset store 未启用")
		return
	}
	pending, err := as.ListPendingScope(taskID, false)
	if err != nil {
		writeInternalError(w, "pending_scope", err)
		return
	}
	approved := 0
	for _, row := range pending {
		if row.Status != "pending" {
			continue
		}
		if _, aerr := as.AddAgentScope(row.TaskID, row.Kind, row.Value,
			fmt.Sprintf("人工批准扩 scope(pending_scope #%d)", row.ID), "manual"); aerr != nil {
			writeErr(w, http.StatusBadRequest, "写入 task_scope 失败: "+aerr.Error())
			return
		}
		if _, derr := as.DecidePendingScope(row.ID, true); derr != nil {
			writeInternalError(w, "pending_scope", derr)
			return
		}
		approved++
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "approved": approved})
}
