package server

// 内网会话子系统 server 层（移植自 ARTEX 0.4.8 的 server/session.go +
// server/intranet.go，只保留 P0 会话相关）。
//
// 职责：
//   - 会话登记/恢复：连接参数加密存 vault，sessions 只存元数据；
//   - /api/sessions 系列接口：列表/详情/exec/read/write/fileop/list/probe；
//   - 每次 exec/read/write/probe 前校验会话资产仍在 task_scope 内；
//   - exec 写 webshell_commands 与平台审计，作为证据链；
//   - 启动时恢复 status=alive 的会话并异步探活陈旧会话。
//
// HTTP 驱动使用 session.DirectHTTPClient 直连，绕开平台代理，避免 webshell
// 请求进 MITM 代理形成回环。

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/3169417664/kaiyang/agent"
	"github.com/3169417664/kaiyang/db"
	isess "github.com/3169417664/kaiyang/session"
	"github.com/3169417664/kaiyang/vault"
)

// sessionRuntime 是 server 侧的会话运行时：DB + 进程内 Registry + vault。
type sessionRuntime struct {
	pg     *db.DB
	store  *db.SessionStore
	reg    *isess.Registry
	vault  *vault.Store
	assets *db.AssetStore
}

// initSessions 初始化会话子系统并在启动时恢复 alive 会话。vault/pg 不可用则
// 保持 nil，所有会话 API/工具返回「未启用」。
func (s *Server) initSessions() {
	if s.sessions != nil || s.m == nil || s.m.pg == nil || s.vault == nil {
		return
	}
	if err := s.m.pg.EnsureSessionTables(); err != nil {
		log.Printf("[session] 建表失败（会话子系统不可用）: %v", err)
		return
	}
	rt := &sessionRuntime{
		pg: s.m.pg, store: db.NewSessionStore(s.m.pg),
		reg: isess.NewRegistry(), vault: s.vault, assets: s.m.Assets(),
	}
	s.sessions = rt
	agent.SetSessionRuntime(rt)

	recs, err := rt.store.ListAlive(s.ctx)
	if err != nil {
		log.Printf("[session] 恢复 alive 会话失败: %v", err)
		return
	}
	restored := 0
	for i := range recs {
		rec := recs[i]
		d, rerr := rt.restoreDriver(s.ctx, &rec)
		if rerr != nil {
			log.Printf("[session] #%d 恢复失败: %v", rec.ID, rerr)
			_ = rt.store.UpdateStatus(s.ctx, rec.ID, "dead", "启动恢复失败: "+rerr.Error())
			continue
		}
		rt.reg.Add(d)
		restored++
		if sessionProbeStale(rec.LastCheckedAt, 5*time.Minute) {
			go rt.startupProbe(rec.ID)
		}
	}
	if restored > 0 {
		log.Printf("[session] 已恢复 %d 个存活会话", restored)
	}
}

func sessionProbeStale(last string, maxAge time.Duration) bool {
	if strings.TrimSpace(last) == "" {
		return true
	}
	t, err := time.Parse(time.RFC3339, last)
	if err != nil {
		return true
	}
	return time.Since(t) > maxAge
}

// startupProbe 是启动后的异步探活（不阻塞服务启动）。
func (rt *sessionRuntime) startupProbe(id int64) {
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	rec, err := rt.store.Get(ctx, id)
	if err != nil || rec == nil {
		return
	}
	d, err := rt.driver(ctx, rec)
	if err != nil {
		_ = rt.store.UpdateStatus(ctx, id, "dead", err.Error())
		return
	}
	if err := d.Test(ctx); err != nil {
		_ = rt.store.UpdateStatus(ctx, id, "dead", err.Error())
		return
	}
	_ = rt.store.UpdateStatus(ctx, id, "alive", "")
}

// restoreDriver 只按 DB 记录 + vault secret 重建驱动，不登记 Registry。
func (rt *sessionRuntime) restoreDriver(ctx context.Context, rec *db.SessionRecord) (*isess.HTTPShell, error) {
	// reverse（penelope）会话只活在 penelope 进程内存里：平台重启后 MCP 端点与
	// token 已随旧进程消失，没有任何可恢复的连接参数。这里如实报错，由
	// initSessions/initReverse 把记录标 dead——绝不能造一个「看起来活着」的驱动。
	if strings.EqualFold(strings.TrimSpace(rec.Kind), reverseSessionKind) {
		return nil, errors.New("reverse 会话不可恢复（penelope 进程内存态）；让目标重新回连，新会话会自动登记")
	}
	sec, err := rt.secret(ctx, rec)
	if err != nil {
		return nil, err
	}
	d, err := isess.RestoreHTTPShell(rec.ID, *sec)
	if err != nil {
		return nil, err
	}
	if rec.URL != "" && sec.URL == "" {
		sec.URL = rec.URL
	}
	return d, nil
}

// secret 从 vault 取回连接参数。credential_id 缺失说明记录不完整。
func (rt *sessionRuntime) secret(ctx context.Context, rec *db.SessionRecord) (*isess.Secret, error) {
	// reverse 会话的 CredentialID 恒为 0（penelope 无口令/无可恢复连接参数）。
	// 提前返回语义化错误，避免把「本来就没有凭据」误报成「记录不完整」。
	if strings.EqualFold(strings.TrimSpace(rec.Kind), reverseSessionKind) {
		return nil, errors.New("reverse 会话无 vault 凭据（进程内存态，不可恢复）")
	}
	if rec.CredentialID <= 0 {
		return nil, errors.New("会话缺少凭据引用（credential_id=0）")
	}
	it, err := rt.vault.Get(ctx, rec.CredentialID, -1)
	if err != nil {
		return nil, fmt.Errorf("读取会话凭据失败: %w", err)
	}
	if it == nil || strings.TrimSpace(it.Secret) == "" {
		return nil, errors.New("会话凭据不存在或为空")
	}
	var sec isess.Secret
	if err := json.Unmarshal([]byte(it.Secret), &sec); err != nil {
		return nil, fmt.Errorf("会话凭据格式非法: %w", err)
	}
	if strings.TrimSpace(sec.URL) == "" {
		sec.URL = rec.URL
	}
	if strings.TrimSpace(sec.Lang) == "" {
		sec.Lang = sessionLangFromKind(rec.Kind)
	}
	if strings.TrimSpace(sec.URL) == "" || strings.TrimSpace(sec.Lang) == "" {
		return nil, errors.New("会话凭据缺少 url/lang")
	}
	return &sec, nil
}

func sessionLangFromKind(kind string) string {
	k := strings.ToLower(strings.TrimSpace(kind))
	switch {
	case strings.Contains(k, "jspenc"):
		return "jspenc"
	case strings.Contains(k, "phpenc"):
		return "phpenc"
	case strings.Contains(k, "jsp"):
		return "jsp"
	case strings.Contains(k, "phpcmd"):
		return "phpcmd"
	case strings.Contains(k, "php"):
		return "php"
	}
	return ""
}

// driver 优先取进程内活会话，缺失时从 DB+vault 恢复并登记。
func (rt *sessionRuntime) driver(ctx context.Context, rec *db.SessionRecord) (isess.Session, error) {
	if d, ok := rt.reg.Get(rec.ID); ok {
		return d, nil
	}
	d, err := rt.restoreDriver(ctx, rec)
	if err != nil {
		return nil, err
	}
	rt.reg.Add(d)
	return d, nil
}

// checkScope 是执行/读写/探活前的硬闸门：会话关联资产必须仍在任务范围内。
func (rt *sessionRuntime) checkScope(rec *db.SessionRecord) error {
	if rt.assets == nil {
		return errors.New("资产库未就绪，无法校验 task_scope")
	}
	if rec.TaskID <= 0 {
		return errors.New("会话未绑定任务，拒绝操作")
	}
	if rec.AssetID <= 0 {
		// reverse 会话的资产是按回连源 IP best-effort 匹配的：目标经 NAT/多跳
		// 回连时可能匹配不到任何资产。此时无法做资产级校验，但仍要求会话归属
		// 任务（上面已校验 TaskID>0）——工具调用本身已经过任务上下文授权。
		// 这是明确的放宽，不是漏检：没有 TaskID 的 reverse 会话依旧被拒绝。
		if strings.EqualFold(strings.TrimSpace(rec.Kind), reverseSessionKind) {
			return nil
		}
		return errors.New("会话未关联资产，无法校验 task_scope；请先绑定资产")
	}
	got, err := rt.assets.GetByIDsInScope(rec.TaskID, []int64{rec.AssetID})
	if err != nil {
		return fmt.Errorf("校验 task_scope 失败: %w", err)
	}
	if len(got) == 0 {
		return fmt.Errorf("会话资产 #%d 不在任务 #%d 的 task_scope 内，拒绝操作", rec.AssetID, rec.TaskID)
	}
	return nil
}

func (rt *sessionRuntime) load(ctx context.Context, id, taskID int64) (*db.SessionRecord, error) {
	rec, err := rt.store.Get(ctx, id)
	if err != nil {
		return nil, err
	}
	if rec == nil {
		return nil, errors.New("会话不存在")
	}
	if taskID > 0 && rec.TaskID != taskID {
		return nil, errors.New("会话不属于当前任务")
	}
	return rec, nil
}

// ---------------- agent.SessionRuntime 实现 ----------------

func sessionView(rec *db.SessionRecord) agent.SessionView {
	return agent.SessionView{
		ID: rec.ID, TaskID: rec.TaskID, AssetID: rec.AssetID, Name: rec.Name,
		Kind: rec.Kind, URL: rec.URL, Host: rec.Host, Platform: rec.Platform,
		Status: rec.Status, HasSecret: rec.HasSecret, LastUsedAt: rec.LastUsedAt,
		LastCheckedAt: rec.LastCheckedAt, LastError: rec.LastError,
	}
}

func (rt *sessionRuntime) ListSessions(ctx context.Context, taskID int64, status string) ([]agent.SessionView, error) {
	recs, err := rt.store.List(ctx, taskID, status, 500)
	if err != nil {
		return nil, err
	}
	out := make([]agent.SessionView, 0, len(recs))
	for i := range recs {
		out = append(out, sessionView(&recs[i]))
	}
	return out, nil
}

func (rt *sessionRuntime) GetSession(ctx context.Context, id, taskID int64) (*agent.SessionView, error) {
	rec, err := rt.load(ctx, id, taskID)
	if err != nil {
		return nil, err
	}
	v := sessionView(rec)
	return &v, nil
}

func (rt *sessionRuntime) ExecSession(ctx context.Context, id, taskID int64, command string, timeout time.Duration, actor string) (agent.SessionExecResult, error) {
	var out agent.SessionExecResult
	rec, err := rt.load(ctx, id, taskID)
	if err != nil {
		return out, err
	}
	if err := rt.checkScope(rec); err != nil {
		return out, err
	}
	d, err := rt.driver(ctx, rec)
	if err != nil {
		return out, err
	}
	started := time.Now()
	stdout, stderr, xerr := d.Exec(ctx, command, timeout)
	ms := time.Since(started).Milliseconds()
	out = agent.SessionExecResult{SessionID: rec.ID, AssetID: rec.AssetID, Stdout: stdout, Stderr: stderr, DurationMS: ms}
	if xerr != nil {
		if errors.Is(xerr, context.DeadlineExceeded) || strings.Contains(strings.ToLower(xerr.Error()), "deadline exceeded") {
			out.TimedOut = true
		}
	}
	status := "ok"
	if xerr != nil {
		status = "error"
	}
	if out.TimedOut {
		status = "timeout"
	}
	_, _ = rt.store.RecordCommand(ctx, db.WebshellCommand{
		SessionID: rec.ID, TaskID: rec.TaskID, Actor: actor, Command: command,
		StdoutPreview: truncateText(stdout, 4000), StderrPreview: truncateText(stderr, 1000),
		DurationMs: ms, Status: status, Error: errText(xerr),
	})
	rt.store.Touch(ctx, rec.ID)
	return out, xerr
}

func (rt *sessionRuntime) ReadSessionFile(ctx context.Context, id, taskID int64, path string) ([]byte, error) {
	rec, err := rt.load(ctx, id, taskID)
	if err != nil {
		return nil, err
	}
	if err := rt.checkScope(rec); err != nil {
		return nil, err
	}
	d, err := rt.driver(ctx, rec)
	if err != nil {
		return nil, err
	}
	data, err := d.ReadFile(ctx, path)
	if err == nil {
		rt.store.Touch(ctx, rec.ID)
	}
	return data, err
}

func (rt *sessionRuntime) WriteSessionFile(ctx context.Context, id, taskID int64, path string, data []byte, actor string) error {
	rec, err := rt.load(ctx, id, taskID)
	if err != nil {
		return err
	}
	if err := rt.checkScope(rec); err != nil {
		return err
	}
	d, err := rt.driver(ctx, rec)
	if err != nil {
		return err
	}
	if err := d.WriteFile(ctx, path, data); err != nil {
		return err
	}
	rt.store.Touch(ctx, rec.ID)
	return nil
}

func (rt *sessionRuntime) ProbeSession(ctx context.Context, id, taskID int64, actor string) (agent.SessionProbeResult, error) {
	var out agent.SessionProbeResult
	rec, err := rt.load(ctx, id, taskID)
	if err != nil {
		return out, err
	}
	if err := rt.checkScope(rec); err != nil {
		return out, err
	}
	d, err := rt.driver(ctx, rec)
	if err != nil {
		_ = rt.store.UpdateStatus(ctx, rec.ID, "dead", err.Error())
		return out, err
	}
	pctx, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()
	terr := d.Test(pctx)
	out = agent.SessionProbeResult{SessionID: rec.ID, AssetID: rec.AssetID, Alive: terr == nil}
	if terr != nil {
		out.Error = terr.Error()
		_ = rt.store.UpdateStatus(ctx, rec.ID, "dead", terr.Error())
	} else {
		out.Status = http.StatusOK
		_ = rt.store.UpdateStatus(ctx, rec.ID, "alive", "")
	}
	return out, nil
}

func errText(err error) string {
	if err == nil {
		return ""
	}
	return truncateText(err.Error(), 1000)
}

// ---------------- HTTP API ----------------

// GET /api/sessions?task_id=&status=
func (s *Server) listIntranetSessions(w http.ResponseWriter, r *http.Request) {
	pg := s.pg(w)
	if pg == nil {
		return
	}
	rt := s.sessions
	if rt == nil {
		writeErr(w, http.StatusServiceUnavailable, "会话子系统未启用（vault 或数据库不可用）")
		return
	}
	var taskID int64
	if v := strings.TrimSpace(r.URL.Query().Get("task_id")); v != "" {
		if n, err := strconv.ParseInt(v, 10, 64); err == nil && n > 0 {
			taskID = n
		}
	}
	status := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("status")))
	recs, err := rt.store.List(r.Context(), taskID, status, 500)
	if err != nil {
		writeInternalError(w, "session", err)
		return
	}
	out := make([]agent.SessionView, 0, len(recs))
	alive, dead, unknown := 0, 0, 0
	for i := range recs {
		out = append(out, sessionView(&recs[i]))
		switch recs[i].Status {
		case "alive":
			alive++
		case "dead":
			dead++
		default:
			unknown++
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"sessions": out,
		"stats":    map[string]any{"alive": alive, "dead": dead, "unknown": unknown},
	})
}

// GET /api/sessions/{id}
func (s *Server) getIntranetSession(w http.ResponseWriter, r *http.Request) {
	pg := s.pg(w)
	if pg == nil {
		return
	}
	rt := s.sessions
	if rt == nil {
		writeErr(w, http.StatusServiceUnavailable, "会话子系统未启用")
		return
	}
	id, ok := pathInt(r, "id")
	if !ok {
		writeErr(w, http.StatusBadRequest, "id 非法")
		return
	}
	rec, err := rt.store.Get(r.Context(), id)
	if err != nil || rec == nil {
		writeErr(w, http.StatusNotFound, "会话不存在")
		return
	}
	cmds, _ := rt.store.ListCommands(r.Context(), id, 100)
	writeJSON(w, http.StatusOK, map[string]any{"session": sessionView(rec), "commands": cmds})
}

// GET /api/sessions/{id}/commands
func (s *Server) listIntranetSessionCommands(w http.ResponseWriter, r *http.Request) {
	pg := s.pg(w)
	if pg == nil {
		return
	}
	rt := s.sessions
	if rt == nil {
		writeErr(w, http.StatusServiceUnavailable, "会话子系统未启用")
		return
	}
	id, ok := pathInt(r, "id")
	if !ok {
		writeErr(w, http.StatusBadRequest, "id 非法")
		return
	}
	cmds, err := rt.store.ListCommands(r.Context(), id, 200)
	if err != nil {
		writeInternalError(w, "session", err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"commands": cmds})
}

// POST /api/sessions — 登记并探测会话。
func (s *Server) createIntranetSession(w http.ResponseWriter, r *http.Request) {
	pg := s.pg(w)
	if pg == nil {
		return
	}
	rt := s.sessions
	if rt == nil {
		writeErr(w, http.StatusServiceUnavailable, "会话子系统未启用（vault 或数据库不可用）")
		return
	}
	var req struct {
		TaskID     int64  `json:"task_id"`
		AssetID    int64  `json:"asset_id"`
		Name       string `json:"name"`
		URL        string `json:"url"`
		Lang       string `json:"lang"`
		Secret     string `json:"secret"`
		Password   string `json:"password"`
		Key        string `json:"key"`
		Method     string `json:"method"`
		CmdParam   string `json:"cmd_param"`
		Encoding   string `json:"encoding"`
		TargetOS   string `json:"target_os"`
		Note       string `json:"note"`
		Authorized bool   `json:"authorized"`
	}
	if !decodeJSON(w, r, &req, maxSmallJSONBodyBytes) {
		return
	}
	if !req.Authorized {
		writeErr(w, http.StatusBadRequest, "必须确认该主机在书面授权范围内（勾选“已授权”）")
		return
	}
	if req.TaskID <= 0 || req.AssetID <= 0 {
		writeErr(w, http.StatusBadRequest, "task_id 与 asset_id 必填（用于范围核对）")
		return
	}
	if rt.assets == nil {
		writeErr(w, http.StatusServiceUnavailable, "资产库未就绪")
		return
	}
	var taskExists bool
	if err := pg.QueryRow(`SELECT EXISTS(SELECT 1 FROM tasks WHERE id=$1 AND deleted_at IS NULL)`, req.TaskID).Scan(&taskExists); err != nil {
		writeInternalError(w, "session", err)
		return
	}
	if !taskExists {
		writeErr(w, http.StatusBadRequest, "绑定的任务不存在或已删除")
		return
	}
	assets, err := rt.assets.GetByIDsInScope(req.TaskID, []int64{req.AssetID})
	if err != nil {
		writeInternalError(w, "session", err)
		return
	}
	if len(assets) == 0 {
		writeErr(w, http.StatusForbidden, "asset_id 不在该任务的 task_scope 内")
		return
	}
	targetURL := strings.TrimSpace(req.URL)
	if !strings.HasPrefix(targetURL, "http://") && !strings.HasPrefix(targetURL, "https://") {
		writeErr(w, http.StatusBadRequest, "url 必须是 http(s) 绝对地址")
		return
	}
	if err := validateWebshellTarget(targetURL); err != nil {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	}
	lang := strings.ToLower(strings.TrimSpace(req.Lang))
	if lang == "" {
		lang = "auto"
	}
	cred := strings.TrimSpace(req.Secret)
	if cred == "" {
		cred = strings.TrimSpace(req.Password)
	}
	if strings.HasSuffix(lang, "enc") && strings.TrimSpace(req.Key) != "" {
		cred = strings.TrimSpace(req.Key)
	}
	pctx, cancel := context.WithTimeout(r.Context(), 40*time.Second)
	defer cancel()
	opts := isess.ProbeOptions{Method: req.Method, CmdParam: req.CmdParam, Encoding: req.Encoding, TargetOS: req.TargetOS}
	var (
		drv  *isess.HTTPShell
		info isess.ProbeInfo
		perr error
	)
	if strings.HasSuffix(lang, "enc") {
		drv, info, perr = isess.ProbeEnc(pctx, targetURL, lang, cred)
	} else {
		drv, info, perr = isess.ProbeWithOptions(pctx, targetURL, cred, lang, opts)
	}
	if perr != nil {
		writeErr(w, http.StatusBadGateway, "会话探测失败: "+perr.Error())
		return
	}
	secJSON, err := json.Marshal(drv.Secret())
	if err != nil {
		writeInternalError(w, "session", err)
		return
	}
	host := ""
	if u, uerr := url.Parse(targetURL); uerr == nil {
		host = u.Hostname()
	}
	meta, _ := json.Marshal(map[string]any{"purpose": "session", "host": host, "kind": info.Kind})
	credID, err := rt.vault.Save(r.Context(), vault.SaveInput{
		TaskID: req.TaskID, AssetID: req.AssetID, Kind: "key", Username: "session",
		Secret: string(secJSON), Meta: meta, Note: "内网会话连接参数",
	}, auditActor(r))
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "保存会话凭据失败: "+err.Error())
		return
	}
	name := strings.TrimSpace(req.Name)
	if name == "" {
		name = targetURL
	}
	// 绕过结论要进 Note：列表页不看 probe JSON，操作员得一眼看到「这个马还能不能执行」。
	note := strings.TrimSpace(req.Note)
	if info.Bypass != "" {
		note = strings.TrimSpace(note + " [disable_functions 绕过: " + info.Bypass + " → " + info.BypassLib + "]")
	} else if info.BypassNote != "" {
		note = strings.TrimSpace(note + " [绕过探测: " + info.BypassNote + "]")
	}
	id, err := rt.store.Create(r.Context(), db.SessionCreate{
		TaskID: req.TaskID, AssetID: req.AssetID, Name: name, Kind: info.Kind,
		URL: targetURL, Host: host, Platform: info.Platform, Note: note,
		Status: "alive", CredentialID: credID,
	})
	if err != nil {
		_ = rt.vault.Delete(r.Context(), credID, auditActor(r))
		writeInternalError(w, "session", err)
		return
	}
	drv.SetID(id)
	rt.reg.Add(drv)
	pg.RecordAudit(auditActor(r), "session", "create", "success", clientIP(r),
		fmt.Sprintf("登记内网会话 #%d", id),
		map[string]any{"session_id": id, "task_id": req.TaskID, "asset_id": req.AssetID, "kind": info.Kind})
	writeJSON(w, http.StatusOK, map[string]any{"id": id, "probe": info})
}

// DELETE /api/sessions/{id}
func (s *Server) deleteIntranetSession(w http.ResponseWriter, r *http.Request) {
	pg := s.pg(w)
	if pg == nil {
		return
	}
	rt := s.sessions
	if rt == nil {
		writeErr(w, http.StatusServiceUnavailable, "会话子系统未启用")
		return
	}
	id, ok := pathInt(r, "id")
	if !ok {
		writeErr(w, http.StatusBadRequest, "id 非法")
		return
	}
	rec, err := rt.store.Get(r.Context(), id)
	if err != nil || rec == nil {
		writeErr(w, http.StatusNotFound, "会话不存在")
		return
	}
	rt.reg.Remove(id)
	if err := rt.store.Delete(r.Context(), id); err != nil {
		writeInternalError(w, "session", err)
		return
	}
	if rec.CredentialID > 0 {
		_ = rt.vault.Delete(r.Context(), rec.CredentialID, auditActor(r))
	}
	pg.RecordAudit(auditActor(r), "session", "delete", "success", clientIP(r),
		fmt.Sprintf("删除内网会话 #%d", id), map[string]any{"session_id": id})
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

// POST /api/sessions/{id}/exec
func (s *Server) execIntranetSession(w http.ResponseWriter, r *http.Request) {
	rt := s.sessions
	if rt == nil {
		writeErr(w, http.StatusServiceUnavailable, "会话子系统未启用")
		return
	}
	id, ok := pathInt(r, "id")
	if !ok {
		writeErr(w, http.StatusBadRequest, "id 非法")
		return
	}
	var req struct {
		Command        string `json:"command"`
		TimeoutSeconds int    `json:"timeout_seconds"`
	}
	if !decodeJSON(w, r, &req, maxSmallJSONBodyBytes) {
		return
	}
	if strings.TrimSpace(req.Command) == "" {
		writeErr(w, http.StatusBadRequest, "command 必填")
		return
	}
	timeout := time.Duration(req.TimeoutSeconds) * time.Second
	if req.TimeoutSeconds <= 0 {
		timeout = 30 * time.Second
	}
	if timeout > 5*time.Minute {
		timeout = 5 * time.Minute
	}
	actor := auditActor(r)
	if actor == "" {
		actor = "admin"
	}
	res, err := rt.ExecSession(r.Context(), id, 0, req.Command, timeout, actor)
	if err != nil {
		writeErr(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"session_id": res.SessionID, "stdout": res.Stdout, "stderr": res.Stderr,
		"duration_ms": res.DurationMS, "timed_out": res.TimedOut,
	})
}

// POST /api/sessions/{id}/read
func (s *Server) readIntranetSessionFile(w http.ResponseWriter, r *http.Request) {
	rt := s.sessions
	if rt == nil {
		writeErr(w, http.StatusServiceUnavailable, "会话子系统未启用")
		return
	}
	id, ok := pathInt(r, "id")
	if !ok {
		writeErr(w, http.StatusBadRequest, "id 非法")
		return
	}
	var req struct {
		Path string `json:"path"`
	}
	if !decodeJSON(w, r, &req, maxSmallJSONBodyBytes) {
		return
	}
	if strings.TrimSpace(req.Path) == "" {
		writeErr(w, http.StatusBadRequest, "path 必填")
		return
	}
	data, err := rt.ReadSessionFile(r.Context(), id, 0, req.Path)
	if err != nil {
		writeErr(w, http.StatusBadGateway, err.Error())
		return
	}
	const max = 64 << 10
	cut := data
	truncated := false
	if len(cut) > max {
		cut = cut[:max]
		truncated = true
	}
	out := map[string]any{"session_id": id, "path": req.Path, "size": len(data), "truncated": truncated}
	if utf8.Valid(cut) {
		out["encoding"] = "utf-8"
		out["content"] = string(cut)
	} else {
		out["encoding"] = "base64"
		out["content_base64"] = base64.StdEncoding.EncodeToString(cut)
	}
	writeJSON(w, http.StatusOK, out)
}

// POST /api/sessions/{id}/write
func (s *Server) writeIntranetSessionFile(w http.ResponseWriter, r *http.Request) {
	rt := s.sessions
	if rt == nil {
		writeErr(w, http.StatusServiceUnavailable, "会话子系统未启用")
		return
	}
	id, ok := pathInt(r, "id")
	if !ok {
		writeErr(w, http.StatusBadRequest, "id 非法")
		return
	}
	var req struct {
		Path string `json:"path"`
		Data string `json:"data"`
		B64  string `json:"data_base64"`
	}
	if !decodeJSON(w, r, &req, maxFileWriteJSONBodyBytes) {
		return
	}
	if strings.TrimSpace(req.Path) == "" {
		writeErr(w, http.StatusBadRequest, "path 必填")
		return
	}
	var payload []byte
	if strings.TrimSpace(req.B64) != "" {
		b, err := base64.StdEncoding.DecodeString(strings.TrimSpace(req.B64))
		if err != nil {
			writeErr(w, http.StatusBadRequest, "data_base64 解码失败")
			return
		}
		payload = b
	} else {
		payload = []byte(req.Data)
	}
	if len(payload) > 8<<20 {
		writeErr(w, http.StatusRequestEntityTooLarge, "单次写入上限 8MB")
		return
	}
	actor := auditActor(r)
	if actor == "" {
		actor = "admin"
	}
	if err := rt.WriteSessionFile(r.Context(), id, 0, req.Path, payload, actor); err != nil {
		writeErr(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "session_id": id, "path": req.Path, "bytes": len(payload)})
}

// sessionFileOps 是文件操作驱动的接口（*session.HTTPShell 实现）。
type sessionFileOps interface {
	DeleteFile(ctx context.Context, path string) error
	RenameFile(ctx context.Context, from, to string) error
	Mkdir(ctx context.Context, path string) error
}

// POST /api/sessions/{id}/fileop  {op: delete|rename|mkdir, path, to}
func (s *Server) fileopIntranetSession(w http.ResponseWriter, r *http.Request) {
	rt := s.sessions
	if rt == nil {
		writeErr(w, http.StatusServiceUnavailable, "会话子系统未启用")
		return
	}
	id, ok := pathInt(r, "id")
	if !ok {
		writeErr(w, http.StatusBadRequest, "id 非法")
		return
	}
	var req struct {
		Op   string `json:"op"`
		Path string `json:"path"`
		To   string `json:"to"`
	}
	if !decodeJSON(w, r, &req, maxSmallJSONBodyBytes) {
		return
	}
	rec, err := rt.load(r.Context(), id, 0)
	if err != nil {
		writeErr(w, http.StatusNotFound, err.Error())
		return
	}
	if err := rt.checkScope(rec); err != nil {
		writeErr(w, http.StatusForbidden, err.Error())
		return
	}
	d, err := rt.driver(r.Context(), rec)
	if err != nil {
		writeErr(w, http.StatusBadGateway, err.Error())
		return
	}
	fo, ok := d.(sessionFileOps)
	if !ok {
		writeErr(w, http.StatusBadRequest, "该会话驱动不支持文件操作")
		return
	}
	op := strings.ToLower(strings.TrimSpace(req.Op))
	switch op {
	case "delete":
		err = fo.DeleteFile(r.Context(), strings.TrimSpace(req.Path))
	case "rename":
		err = fo.RenameFile(r.Context(), strings.TrimSpace(req.Path), strings.TrimSpace(req.To))
	case "mkdir":
		err = fo.Mkdir(r.Context(), strings.TrimSpace(req.Path))
	default:
		writeErr(w, http.StatusBadRequest, "op 只支持 delete/rename/mkdir")
		return
	}
	if err != nil {
		writeErr(w, http.StatusBadGateway, err.Error())
		return
	}
	rt.store.Touch(r.Context(), id)
	s.pg(w).RecordAudit(auditActor(r), "session", "fileop", "success", clientIP(r),
		fmt.Sprintf("会话 #%d 文件操作 %s", id, op), map[string]any{"session_id": id, "op": op})
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "op": op})
}

// POST /api/sessions/{id}/list  {path}
func (s *Server) listIntranetSessionDir(w http.ResponseWriter, r *http.Request) {
	rt := s.sessions
	if rt == nil {
		writeErr(w, http.StatusServiceUnavailable, "会话子系统未启用")
		return
	}
	id, ok := pathInt(r, "id")
	if !ok {
		writeErr(w, http.StatusBadRequest, "id 非法")
		return
	}
	var req struct {
		Path string `json:"path"`
	}
	if !decodeJSON(w, r, &req, maxSmallJSONBodyBytes) {
		return
	}
	path := strings.TrimSpace(req.Path)
	if path == "" {
		path = "."
	}
	rec, err := rt.load(r.Context(), id, 0)
	if err != nil {
		writeErr(w, http.StatusNotFound, err.Error())
		return
	}
	if err := rt.checkScope(rec); err != nil {
		writeErr(w, http.StatusForbidden, err.Error())
		return
	}
	d, err := rt.driver(r.Context(), rec)
	if err != nil {
		writeErr(w, http.StatusBadGateway, err.Error())
		return
	}
	var entries []map[string]any
	if hs, ok := d.(*isess.HTTPShell); ok && hs.PHPNative() {
		list, lerr := hs.ListDir(r.Context(), path)
		if lerr != nil {
			writeErr(w, http.StatusBadGateway, lerr.Error())
			return
		}
		for _, e := range list {
			entries = append(entries, map[string]any{"name": e.Name, "is_dir": e.IsDir, "size": e.Size})
		}
	} else {
		out, _, xerr := d.Exec(r.Context(), "ls -la -- "+sessionShellQuote(path), 30*time.Second)
		if xerr != nil {
			writeErr(w, http.StatusBadGateway, xerr.Error())
			return
		}
		entries = parseLsLa(out)
	}
	writeJSON(w, http.StatusOK, map[string]any{"session_id": id, "path": path, "entries": entries})
}

// POST /api/sessions/{id}/probe
func (s *Server) probeIntranetSession(w http.ResponseWriter, r *http.Request) {
	rt := s.sessions
	if rt == nil {
		writeErr(w, http.StatusServiceUnavailable, "会话子系统未启用")
		return
	}
	id, ok := pathInt(r, "id")
	if !ok {
		writeErr(w, http.StatusBadRequest, "id 非法")
		return
	}
	res, err := rt.ProbeSession(r.Context(), id, 0, auditActor(r))
	if err != nil {
		writeErr(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"id": res.SessionID, "alive": res.Alive, "status": res.Status, "error": res.Error,
		"checked_at": time.Now().Format(time.RFC3339),
	})
}

func sessionShellQuote(p string) string {
	return "'" + strings.ReplaceAll(p, "'", `'\''`) + "'"
}

// parseLsLa 解析 `ls -la` 输出为目录项（JSP 等非 PHP 马的列目录回退路径）。
func parseLsLa(out string) []map[string]any {
	entries := []map[string]any{}
	for _, line := range strings.Split(out, "\n") {
		line = strings.TrimRight(line, "\r")
		fields := strings.Fields(line)
		if len(fields) < 9 || fields[0] == "total" {
			continue
		}
		name := strings.Join(fields[8:], " ")
		if i := strings.Index(name, " -> "); i >= 0 {
			name = name[:i]
		}
		if name == "." || name == ".." || name == "" {
			continue
		}
		var size int64
		_, _ = fmt.Sscan(fields[4], &size)
		entries = append(entries, map[string]any{
			"name": name, "is_dir": strings.HasPrefix(fields[0], "d"), "size": size,
		})
	}
	return entries
}
