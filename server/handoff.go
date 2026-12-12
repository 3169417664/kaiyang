package server

// 外网→内网任务移交（session handoff）。移植自 ARTEX 0.4.8 的 server/handoff.go。
//
// 以一个立足点会话为起点建子任务：初始 scope 只登记立足点主机 /32
// (source='manual')，通过 SourceTaskIDs 只读继承源任务上下文资产，parent_ref
// 父子关联。新网段一律走 pending_scope 人工审批。同一会话重复交接返回已有任务
// （按 parent_ref + 固定描述去重），不重复建任务。

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"

	"github.com/3169417664/kaiyang/db"
)

// sessionHandoffMu 串行化交接检查/创建，避免同一会话并发请求建出两个子任务。
// 单实例进程内足够；跨进程的最终一致性由 parent_ref + 描述去重查询兜底。
var sessionHandoffMu sync.Mutex

func handoffDescription(sessionID int64) string {
	return fmt.Sprintf("内网横向(立足点会话 #%d)", sessionID)
}

// handoffHostIP 确定立足点主机 IP：优先会话关联资产（资产带解析后的 IP），
// 回落会话 URL 的 IP 字面量 host，再回落会话 Host。
func (s *Server) handoffHostIP(rec *db.SessionRecord) string {
	if rec.AssetID > 0 && s.m.Assets() != nil {
		if assets, err := s.m.Assets().GetByIDs([]int64{rec.AssetID}); err == nil {
			for _, a := range assets {
				if a.IP != "" {
					return a.IP
				}
			}
		}
	}
	if u, err := url.Parse(rec.URL); err == nil {
		if h := u.Hostname(); net.ParseIP(h) != nil {
			return h
		}
	}
	if h := strings.TrimSpace(rec.Host); net.ParseIP(h) != nil {
		return h
	}
	return ""
}

// handoffGoal 构造移交 goal 文本：立足点信息 + 未授权 pending 网段 + 已授权
// scope（仅背景参考）+ 内网纪律。
func handoffGoal(rec *db.SessionRecord, hostIP string, pending []db.PendingScope, scope []db.TaskScope) string {
	var b strings.Builder
	fmt.Fprintf(&b, "内网横向：以会话 #%d（%s，%s）所在的立足点主机 %s 为起点，向内网纵深拓展。\n",
		rec.ID, rec.Kind, rec.URL, hostIP)
	fmt.Fprintf(&b, "立足点：session_id=%d kind=%s url=%s asset_id=%d。\n",
		rec.ID, rec.Kind, rec.URL, rec.AssetID)
	if len(pending) > 0 {
		segs := make([]string, 0, len(pending))
		for _, p := range pending {
			segs = append(segs, p.Value)
		}
		fmt.Fprintf(&b, "原任务已发现但【未授权】的网段（严禁直接动，需人工批准）：%s。\n", strings.Join(segs, "、"))
	}
	if len(scope) > 0 {
		items := make([]string, 0, len(scope))
		for _, sc := range scope {
			v := sc.Domain + sc.Net + sc.Value
			if v != "" {
				items = append(items, fmt.Sprintf("%s=%s", sc.Kind, v))
			}
		}
		if len(items) > 0 {
			fmt.Fprintf(&b, "原任务已授权 scope（仅背景参考，不自动继承授权）：%s。\n", strings.Join(items, "、"))
		}
	}
	b.WriteString("\n纪律：\n")
	fmt.Fprintf(&b, "1. 本任务初始授权 scope 只有立足点主机 %s/32；被动侦察发现的新网段一律先登记 pending_scope 等人工审批，批准前不得对新网段主动探测/发包。\n", hostIP)
	b.WriteString("2. 被动优先：先做只读侦察（网卡/路由/邻居/监听），被动信息不够再考虑主动慢扫（另过 guard 审批）。\n")
	b.WriteString("3. 需要出立足点的网络访问走隧道/代理，不要直接在立足点外盲目扫描。\n")
	b.WriteString("4. 动静控制：经会话的命令注意 OPSEC（日志/进程/网络留痕），避免大批量高噪声动作。\n")
	return b.String()
}

// findExistingHandoff 返回同一会话已创建的子任务 id（0=没有）。去重键为
// parent_ref=源任务 id + 固定描述（描述只含会话 id，不受 IP 变化影响）。
func (s *Server) findExistingHandoff(sourceTaskID int64, desc string) (int64, error) {
	if s.m == nil || s.m.pg == nil || sourceTaskID <= 0 {
		return 0, nil
	}
	var id int64
	err := s.m.pg.QueryRow(`SELECT id FROM tasks
WHERE deleted_at IS NULL AND parent_ref=$1 AND description=$2
ORDER BY id LIMIT 1`, strconv.FormatInt(sourceTaskID, 10), desc).Scan(&id)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return 0, nil
		}
		return 0, err
	}
	return id, nil
}

// createHandoffTask 建子任务并返回 (taskID, existing, error)。existing=true 表示
// 命中同一会话的历史交接。调用方负责按需启动引擎。
func (s *Server) createHandoffTask(ctx context.Context, rec *db.SessionRecord, src *db.Task) (int64, bool, error) {
	desc := handoffDescription(rec.ID)

	sessionHandoffMu.Lock()
	defer sessionHandoffMu.Unlock()

	if id, err := s.findExistingHandoff(src.ID, desc); err != nil {
		return 0, false, fmt.Errorf("查询已有交接失败: %w", err)
	} else if id > 0 {
		return id, true, nil
	}

	hostIP := s.handoffHostIP(rec)
	if hostIP == "" {
		return 0, false, fmt.Errorf("无法确定立足点主机 IP（资产无 IP 且会话 URL 非 IP 字面量）")
	}
	as := s.m.Assets()
	if as == nil {
		return 0, false, fmt.Errorf("asset store 未启用")
	}
	pending, err := as.ListPendingScope(src.ID, false)
	if err != nil {
		return 0, false, fmt.Errorf("pending_scope 读取失败: %w", err)
	}
	scope, err := as.ListTaskScope(src.ID)
	if err != nil {
		return 0, false, fmt.Errorf("task_scope 读取失败: %w", err)
	}
	goal := handoffGoal(rec, hostIP, pending, scope)
	t, err := s.m.CreateTaskWithOptions(desc, goal, db.TaskCreateOptions{
		Name:          desc,
		SourceTaskIDs: []int64{src.ID},
	})
	if err != nil {
		return 0, false, fmt.Errorf("建子任务失败: %w", err)
	}
	newID, perr := strconv.ParseInt(t.ID, 10, 64)
	if perr != nil || newID <= 0 {
		return 0, false, fmt.Errorf("子任务 id 非法: %s", t.ID)
	}
	// 初始 scope 只登记立足点主机 /32（人工来源；guard 现查 scope，即时生效）。
	if _, err := as.AddAgentScope(newID, "ip", hostIP,
		fmt.Sprintf("handoff 立足点(session #%d)", rec.ID), "manual"); err != nil {
		return newID, false, fmt.Errorf("登记立足点 scope 失败: %w", err)
	}
	if err := s.m.pg.SetParentRef(newID, strconv.FormatInt(src.ID, 10)); err != nil {
		return newID, false, fmt.Errorf("写 parent_ref 失败: %w", err)
	}
	t.ParentRef = strconv.FormatInt(src.ID, 10)
	return newID, false, nil
}

// POST /api/sessions/{id}/handoff — 外网→内网任务移交，返回 {task_id, existing}。
func (s *Server) sessionHandoff(w http.ResponseWriter, r *http.Request) {
	pg := s.pg(w)
	if pg == nil {
		return
	}
	id, ok := pathInt(r, "id")
	if !ok || id <= 0 {
		writeErr(w, http.StatusBadRequest, "id 非法")
		return
	}
	var rec *db.SessionRecord
	var err error
	if s.sessions != nil {
		rec, err = s.sessions.store.Get(r.Context(), id)
	} else {
		// handoff 只需要会话元数据（DB），不依赖 vault/驱动；会话运行时未初始化时
		// 仍允许交接（测试与只读管理面场景）。
		rec, err = db.NewSessionStore(pg).Get(r.Context(), id)
	}
	if err != nil {
		writeInternalError(w, "session", err)
		return
	}
	if rec == nil {
		writeErr(w, http.StatusNotFound, fmt.Sprintf("会话 %d 不存在", id))
		return
	}
	if rec.TaskID <= 0 {
		writeErr(w, http.StatusBadRequest, "会话未绑定来源任务，无法交接")
		return
	}
	src, err := pg.GetTask(rec.TaskID)
	if err != nil {
		writeInternalError(w, "session", err)
		return
	}
	if src == nil {
		writeErr(w, http.StatusNotFound, fmt.Sprintf("会话 %d 的来源任务 #%d 不存在", id, rec.TaskID))
		return
	}
	taskID, existing, err := s.createHandoffTask(r.Context(), rec, src)
	if err != nil {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	}
	if !existing && s.engine != nil {
		if t, ok := s.m.Task(strconv.FormatInt(taskID, 10)); ok {
			s.launchTask(t, t.Description+" "+t.Goal, false)
		}
	}
	pg.RecordAudit(auditActor(r), "session", "handoff", "success", clientIP(r),
		fmt.Sprintf("会话 #%d 移交为内网任务 #%d", rec.ID, taskID),
		map[string]any{"session_id": rec.ID, "source_task_id": src.ID, "task_id": taskID, "existing": existing})
	writeJSON(w, http.StatusOK, map[string]any{
		"task_id":  strconv.FormatInt(taskID, 10),
		"existing": existing,
	})
}
