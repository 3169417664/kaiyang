package server

// WebShell 台账：登记 / 列表 / 详情 / 执行（S2 下放自 Pojun 内部版 v0.10，
// 上游 KAIYANG 合入 v0.4.124）。
//
// 边界：仅授权用户手工登记/执行；必须显式勾选「已授权」并绑定任务；请求模板
// 加密存保险库（API 只回 has_template，永不回显 secret）；每次执行（含探活）
// 写 webshell_audit 与平台审计。
//
// 出口：统一走 Manager.ProxyAddr() 的优先级链（录制代理 → 代理池 → 全局代理 →
// 直连），与 agent 的 bash/WebFetch 同源；记录请求方法/URL 与响应预览作为证据。

import (
	"context"
	"crypto/tls"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"github.com/3169417664/kaiyang/vault"
)

type webshellRow struct {
	ID            int64  `json:"id"`
	TaskID        int64  `json:"task_id"`
	AssetID       int64  `json:"asset_id,omitempty"`
	Name          string `json:"name"`
	URL           string `json:"url"`
	Method        string `json:"method"`
	Encoding      string `json:"encoding"`
	Kind          string `json:"kind"`
	Host          string `json:"host"`
	OS            string `json:"os"`
	Privilege     string `json:"privilege"`
	Path          string `json:"path"`
	Note          string `json:"note"`
	FindingID     int64  `json:"finding_id,omitempty"`
	Source        string `json:"source"`
	Authorized    bool   `json:"authorized"`
	HasTemplate   bool   `json:"has_template"`
	CreatedAt     string `json:"created_at,omitempty"`
	UpdatedAt     string `json:"updated_at,omitempty"`
	LastUsedAt    string `json:"last_used_at,omitempty"`
	LastCheckedAt string `json:"last_checked_at,omitempty"`
	LastError     string `json:"last_error,omitempty"`
	LastStatus    int    `json:"last_status,omitempty"`
	credID        int64  // vault 引用；绝不序列化
}

const webshellCols = `id,task_id,asset_id,name,url,method,encoding,authorized,created_at,updated_at,last_used_at,COALESCE(last_status,0),
COALESCE(kind,''),COALESCE(host,''),COALESCE(os,''),COALESCE(privilege,''),COALESCE(path,''),COALESCE(note,''),
COALESCE(finding_id,0),COALESCE(source,''),credential_id,last_checked_at,COALESCE(last_error,'')`

func scanWebshellRow(row interface{ Scan(...any) error }) (webshellRow, error) {
	var x webshellRow
	var created time.Time
	var updated, used, checked *time.Time
	err := row.Scan(&x.ID, &x.TaskID, &x.AssetID, &x.Name, &x.URL, &x.Method, &x.Encoding,
		&x.Authorized, &created, &updated, &used, &x.LastStatus,
		&x.Kind, &x.Host, &x.OS, &x.Privilege, &x.Path, &x.Note, &x.FindingID, &x.Source, &x.credID,
		&checked, &x.LastError)
	if err != nil {
		return x, err
	}
	x.HasTemplate = x.credID > 0
	x.CreatedAt = created.Format(time.RFC3339)
	if updated != nil {
		x.UpdatedAt = updated.Format(time.RFC3339)
	}
	if used != nil {
		x.LastUsedAt = used.Format(time.RFC3339)
	}
	if checked != nil {
		x.LastCheckedAt = checked.Format(time.RFC3339)
	}
	return x, nil
}

// GET /api/webshells?q=&task_id=&status=alive|dead|unchecked
func (s *Server) listWebshells(w http.ResponseWriter, r *http.Request) {
	pg := s.pg(w)
	if pg == nil {
		return
	}
	q := r.URL.Query()
	var conds []string
	var args []any
	if v := strings.TrimSpace(q.Get("q")); v != "" {
		args = append(args, "%"+v+"%")
		conds = append(conds, fmt.Sprintf("(name ILIKE $%d OR url ILIKE $%d OR host ILIKE $%d OR note ILIKE $%d OR path ILIKE $%d)",
			len(args), len(args), len(args), len(args), len(args)))
	}
	if v := strings.TrimSpace(q.Get("task_id")); v != "" {
		if id, err := strconv.ParseInt(v, 10, 64); err == nil && id > 0 {
			args = append(args, id)
			conds = append(conds, fmt.Sprintf("task_id=$%d", len(args)))
		}
	}
	switch strings.TrimSpace(q.Get("status")) {
	case "alive":
		// 探活标记校验失败时 last_error 非空，即使 HTTP 200 也不能算存活。
		conds = append(conds, "last_status BETWEEN 200 AND 399 AND COALESCE(last_error,'')=''")
	case "dead":
		conds = append(conds, "(last_status IS NULL OR last_status < 200 OR last_status >= 400 OR COALESCE(last_error,'')<>'')")
	case "unchecked":
		conds = append(conds, "last_checked_at IS NULL")
	}
	where := ""
	if len(conds) > 0 {
		where = " WHERE " + strings.Join(conds, " AND ")
	}
	rows, err := pg.Query(`SELECT `+webshellCols+` FROM webshells`+where+` ORDER BY id DESC LIMIT 500`, args...)
	if err != nil {
		writeInternalError(w, "webshell", err)
		return
	}
	defer rows.Close()
	out := []webshellRow{}
	groups := map[int64]int{}
	alive, dead, unchecked := 0, 0, 0
	for rows.Next() {
		x, err := scanWebshellRow(rows)
		if err != nil {
			writeInternalError(w, "webshell", err)
			return
		}
		out = append(out, x)
		groups[x.TaskID]++
		switch {
		case x.LastCheckedAt == "":
			unchecked++
		case x.LastStatus >= 200 && x.LastStatus < 400 && x.LastError == "":
			alive++
		default:
			dead++
		}
	}
	if err := rows.Err(); err != nil {
		writeInternalError(w, "webshell", err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"webshells": out,
		"stats":     map[string]any{"alive": alive, "dead": dead, "unchecked": unchecked, "by_task": groups},
	})
}

// GET /api/webshells/{id} — 详情（不含请求模板 secret）。
func (s *Server) getWebshell(w http.ResponseWriter, r *http.Request) {
	pg := s.pg(w)
	if pg == nil {
		return
	}
	id, ok := pathInt(r, "id")
	if !ok {
		writeErr(w, http.StatusBadRequest, "id 非法")
		return
	}
	x, _, err := s.webshellByID(id)
	if err != nil {
		writeErr(w, http.StatusNotFound, "记录不存在")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"webshell": x})
}

// POST /api/webshells
func (s *Server) createWebshell(w http.ResponseWriter, r *http.Request) {
	pg := s.pg(w)
	if pg == nil {
		return
	}
	var req struct {
		TaskID       int64  `json:"task_id"`
		AssetID      int64  `json:"asset_id"`
		Name         string `json:"name"`
		URL          string `json:"url"`
		Method       string `json:"method"`
		BodyTemplate string `json:"body_template"`
		Encoding     string `json:"encoding"`
		Kind         string `json:"kind"`
		Host         string `json:"host"`
		OS           string `json:"os"`
		Privilege    string `json:"privilege"`
		Path         string `json:"path"`
		Note         string `json:"note"`
		FindingID    int64  `json:"finding_id"`
		Authorized   bool   `json:"authorized"`
	}
	if !decodeJSON(w, r, &req, maxMediumJSONBodyBytes) {
		return
	}
	if !req.Authorized {
		writeErr(w, http.StatusBadRequest, "必须确认该主机在书面授权范围内（勾选“已授权”）")
		return
	}
	if req.TaskID <= 0 {
		writeErr(w, http.StatusBadRequest, "必须绑定任务 id（用于审计与范围核对）")
		return
	}
	var taskExists bool
	if err := pg.QueryRow(`SELECT EXISTS(SELECT 1 FROM tasks WHERE id=$1 AND deleted_at IS NULL)`, req.TaskID).Scan(&taskExists); err != nil {
		writeInternalError(w, "webshell", err)
		return
	}
	if !taskExists {
		writeErr(w, http.StatusBadRequest, "绑定的任务不存在或已删除")
		return
	}
	targetURL := strings.TrimSpace(req.URL)
	if !strings.HasPrefix(targetURL, "http://") && !strings.HasPrefix(targetURL, "https://") {
		writeErr(w, http.StatusBadRequest, "url 必须是 http(s) 绝对地址")
		return
	}
	tpl := strings.TrimSpace(req.BodyTemplate)
	method := strings.ToUpper(strings.TrimSpace(req.Method))
	if method == "" {
		method = http.MethodPost
	}
	if method != http.MethodPost && method != http.MethodGet {
		writeErr(w, http.StatusBadRequest, "method 只支持 POST/GET")
		return
	}
	enc := strings.ToLower(strings.TrimSpace(req.Encoding))
	if enc != "base64" {
		enc = "raw"
	}
	if err := validateWebshellTemplate(targetURL, tpl, enc); err != nil {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	}
	// 空模板不写保险库（credential_id=0）：GET 型 shell 的占位符只出现在 url 上。
	credID := int64(0)
	if tpl != "" {
		if s.vault == nil {
			writeErr(w, http.StatusServiceUnavailable, "凭据保险库未初始化")
			return
		}
		meta, _ := json.Marshal(map[string]any{"purpose": "webshell", "url": targetURL})
		cid, err := s.vault.Save(r.Context(), vault.SaveInput{
			TaskID: req.TaskID, AssetID: req.AssetID, Kind: "key", Username: "webshell",
			Secret: tpl, Meta: meta,
		}, auditActor(r))
		if err != nil {
			writeErr(w, http.StatusInternalServerError, "保存请求模板失败: "+err.Error())
			return
		}
		credID = cid
	}
	name := strings.TrimSpace(req.Name)
	if name == "" {
		name = targetURL
	}
	host := strings.TrimSpace(req.Host)
	if host == "" {
		if u, err := url.Parse(targetURL); err == nil {
			host = u.Hostname()
		}
	}
	var id int64
	err := pg.QueryRow(`INSERT INTO webshells(task_id,asset_id,name,url,method,credential_id,body_template,encoding,authorized,
kind,host,os,privilege,path,note,finding_id,source,updated_at)
VALUES($1,$2,$3,$4,$5,$6,'',$7,true,$8,$9,$10,$11,$12,$13,$14,'manual',now()) RETURNING id`,
		req.TaskID, req.AssetID, name, targetURL, method, credID, enc,
		strings.TrimSpace(req.Kind), host, strings.TrimSpace(req.OS), strings.TrimSpace(req.Privilege),
		strings.TrimSpace(req.Path), strings.TrimSpace(req.Note), req.FindingID).Scan(&id)
	if err != nil {
		if credID > 0 && s.vault != nil {
			_ = s.vault.Delete(r.Context(), credID, auditActor(r))
		}
		writeInternalError(w, "webshell", err)
		return
	}
	pg.RecordAudit(auditActor(r), "webshell", "create", "success", clientIP(r),
		fmt.Sprintf("登记 WebShell #%d", id), map[string]any{"webshell_id": id, "task_id": req.TaskID, "url": targetURL})
	writeJSON(w, http.StatusOK, map[string]any{"id": id})
}

// validateWebshellTemplate 允许占位符只出现在 URL 上（GET shell / 查询参数型），
// 也允许 body 为空；但至少一处要有占位符，且必须与编码匹配。
func validateWebshellTemplate(rawURL, tpl, enc string) error {
	hasCmd := strings.Contains(rawURL, "{cmd}") || strings.Contains(tpl, "{cmd}")
	hasB64 := strings.Contains(rawURL, "{b64}") || strings.Contains(tpl, "{b64}")
	if !hasCmd && !hasB64 {
		return errors.New("url 或 body_template 必须包含 {cmd} 或 {b64} 占位符")
	}
	if enc == "base64" && !hasB64 {
		return errors.New("base64 编码的模板必须包含 {b64} 占位符")
	}
	if enc == "raw" && !hasCmd {
		return errors.New("raw 编码的模板必须包含 {cmd} 占位符")
	}
	return nil
}

// DELETE /api/webshells/{id}
func (s *Server) deleteWebshell(w http.ResponseWriter, r *http.Request) {
	pg := s.pg(w)
	if pg == nil {
		return
	}
	id, ok := pathInt(r, "id")
	if !ok {
		writeErr(w, http.StatusBadRequest, "id 非法")
		return
	}
	var credID int64
	_ = pg.QueryRow(`SELECT credential_id FROM webshells WHERE id=$1`, id).Scan(&credID)
	res, err := pg.Exec(`DELETE FROM webshells WHERE id=$1`, id)
	if err != nil {
		writeInternalError(w, "webshell", err)
		return
	}
	if n, _ := res.RowsAffected(); n == 0 {
		writeErr(w, http.StatusNotFound, "记录不存在")
		return
	}
	if credID > 0 && s.vault != nil {
		_ = s.vault.Delete(r.Context(), credID, auditActor(r))
	}
	pg.RecordAudit(auditActor(r), "webshell", "delete", "success", clientIP(r),
		fmt.Sprintf("删除 WebShell #%d", id), map[string]any{"webshell_id": id})
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (s *Server) webshellByID(id int64) (*webshellRow, int64, error) {
	x, err := scanWebshellRow(s.m.pg.QueryRow(`SELECT `+webshellCols+` FROM webshells WHERE id=$1`, id))
	if err != nil {
		return nil, 0, err
	}
	return &x, x.credID, nil
}

// POST /api/webshells/{id}/exec
func (s *Server) execWebshell(w http.ResponseWriter, r *http.Request) {
	pg := s.pg(w)
	if pg == nil {
		return
	}
	id, ok := pathInt(r, "id")
	if !ok {
		writeErr(w, http.StatusBadRequest, "id 非法")
		return
	}
	var req struct {
		Command string `json:"command"`
	}
	if !decodeJSON(w, r, &req, maxSmallJSONBodyBytes) {
		return
	}
	if strings.TrimSpace(req.Command) == "" {
		writeErr(w, http.StatusBadRequest, "command 必填")
		return
	}
	x, credID, err := s.webshellByID(id)
	if err != nil {
		writeErr(w, http.StatusNotFound, "记录不存在")
		return
	}
	if !x.Authorized {
		writeErr(w, http.StatusForbidden, "该记录未标记为已授权")
		return
	}
	actor := auditActor(r)
	if actor == "" {
		actor = "admin"
	}
	status, body, err := s.execWebshellCommand(r.Context(), x, credID, req.Command, actor)
	if err != nil {
		writeErr(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"status": status,
		"body":   body,
		"note":   "已执行并写审计；命令与输出不要贴进报告，报告里用「WebShell#id」指代。",
	})
}

// webshellHTTPClient builds the outbound client for shell traffic. 走 Manager 的
// 统一出口（录制代理 → 池 → 全局 → 直连），交互进 webshell_audit 作为证据。
// 目标常见自签证书 / 只有 IP 没有 SAN 的证书，严格校验会让所有命令执行直接失败
// （x509: doesn't contain any IP SANs）；目标已拿下，证书链不是这条链路的信任边界。
func (s *Server) webshellHTTPClient(timeout time.Duration) *http.Client {
	tr := proxyTransport(s.m.ProxyAddr(), s.m.ProxyCACert())
	if tr == nil {
		tr = &http.Transport{}
	}
	if tr.TLSClientConfig == nil {
		tr.TLSClientConfig = &tls.Config{}
	}
	// 已拿下的目标常见自签/IP 证书；WebShell 通道的信任边界是凭据与出口，
	// 不是目标证书链。仅管理员/operator 登记的目标可达此路径。
	// codeql[go/disabled-certificate-check] 已授权目标的自签/IP 证书不是信任边界
	tr.TLSClientConfig.InsecureSkipVerify = true //nolint:gosec
	return &http.Client{Transport: tr, Timeout: timeout}
}

// validateWebshellTarget 只做最低限度的越界拦截：WebShell 目标由 operator
// 显式登记并勾选授权，允许内网/回环靶机；但云元数据与链路本地地址不是
// 「已拿下的 WebShell」，不应成为反弹到云控制面的通道。
func validateWebshellTarget(raw string) error {
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || u.Host == "" {
		return errors.New("WebShell 目标地址无效")
	}
	if u.Scheme != "http" && u.Scheme != "https" {
		return errors.New("WebShell 目标只支持 http/https")
	}
	host := strings.ToLower(strings.TrimSuffix(u.Hostname(), "."))
	if host == "metadata.google.internal" || host == "100.100.100.200" ||
		strings.HasPrefix(host, "169.254.") || host == "fd00:ec2::254" {
		return errors.New("拒绝访问云元数据/链路本地地址")
	}
	return nil
}

// execWebshellCommand 是页面手工执行与探活共用的发送/审计链路。
func (s *Server) execWebshellCommand(ctx context.Context, x *webshellRow, credID int64, command, actor string) (int, string, error) {
	tpl := ""
	if credID > 0 {
		if s.vault == nil {
			return 0, "", errors.New("凭据保险库未初始化")
		}
		it, err := s.vault.Get(ctx, credID, -1)
		if err != nil || it == nil {
			return 0, "", errors.New("读取请求模板失败")
		}
		tpl = it.Secret
	}
	b64 := base64.StdEncoding.EncodeToString([]byte(command))
	var body string
	// 占位符同时支持 body 与 URL（GET shell / 查询参数型）；模板为空时按空 body
	// 处理（占位符只写在 url 上的 GET 型）。
	if x.Encoding == "base64" {
		body = strings.ReplaceAll(tpl, "{b64}", b64)
	} else {
		body = strings.ReplaceAll(tpl, "{cmd}", command)
	}
	targetURL := x.URL
	if x.Encoding == "base64" {
		targetURL = strings.ReplaceAll(targetURL, "{b64}", url.QueryEscape(b64))
	} else {
		targetURL = strings.ReplaceAll(targetURL, "{cmd}", url.QueryEscape(command))
	}
	if err := validateWebshellTarget(targetURL); err != nil {
		return 0, "", err
	}
	cctx, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()
	// targetURL 来自管理员/operator 登记并显式勾选「已授权」的 WebShell 记录，
	// 不是匿名输入；仍拒绝云元数据等明显越界目标（validateWebshellTarget）。
	hr, err := http.NewRequestWithContext(cctx, x.Method, targetURL, strings.NewReader(body))
	if err != nil {
		return 0, "", err
	}
	hr.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	client := s.webshellHTTPClient(30 * time.Second)
	started := time.Now()
	// codeql[go/request-forgery]
	resp, err := client.Do(hr)
	if err != nil {
		msg := fmt.Sprintf("请求失败: %v", err)
		_ = s.recordWebshellAudit(x, actor, command, 0, x.Method, targetURL, "", msg, time.Since(started))
		_, _ = s.m.pg.Exec(`UPDATE webshells SET last_used_at=now(), last_status=NULL WHERE id=$1`, x.ID)
		return 0, "", fmt.Errorf("请求失败: %w", err)
	}
	defer resp.Body.Close()
	data, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	preview := previewText(string(data), 2000)
	if _, uerr := s.m.pg.Exec(`UPDATE webshells SET last_used_at=now(), last_status=$1 WHERE id=$2`, resp.StatusCode, x.ID); uerr != nil {
		log.Printf("[webshell] #%d 更新最近状态失败: %v", x.ID, uerr)
	}
	if aerr := s.recordWebshellAudit(x, actor, command, resp.StatusCode, x.Method, targetURL, preview, "", time.Since(started)); aerr != nil {
		// 命令已经发出，不能回滚；但审计是这条链路的硬要求，必须让操作者知道。
		log.Printf("[webshell] #%d 审计写入失败: %v", x.ID, aerr)
		return 0, "", errors.New("命令已执行，但审计写入失败；请立即检查数据库并手工补录")
	}
	return resp.StatusCode, string(data), nil
}

func (s *Server) recordWebshellAudit(x *webshellRow, actor, command string, status int, method, rawURL, preview, errText string, dur time.Duration) error {
	durMs := dur.Milliseconds()
	if durMs < 0 {
		durMs = 0
	}
	_, err := s.m.pg.Exec(`INSERT INTO webshell_audit(webshell_id,task_id,actor,command,status,method,url,response_preview,error,duration_ms)
VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)`,
		x.ID, x.TaskID, actor, command, status, method, truncateText(redactWebshellURL(rawURL), 2048), preview, truncateText(errText, 1000), durMs)
	if err == nil {
		result := "success"
		if status == 0 || status >= 400 {
			result = "fail"
		}
		s.m.pg.RecordAudit(actor, "webshell", "exec", result, "",
			fmt.Sprintf("执行 WebShell #%d（HTTP %d）", x.ID, status),
			map[string]any{"webshell_id": x.ID, "task_id": x.TaskID, "status": status, "duration_ms": durMs})
	}
	return err
}

// redactWebshellURL 只保留 URL 骨架，避免把命令/凭据长期留在证据表里。
func redactWebshellURL(raw string) string {
	u, err := url.Parse(raw)
	if err != nil {
		return raw
	}
	u.RawQuery = "{cmd}"
	u.Fragment = ""
	return u.String()
}

func truncateText(s string, maxRunes int) string {
	s = strings.ToValidUTF8(s, "?")
	r := []rune(s)
	if len(r) <= maxRunes {
		return s
	}
	return string(r[:maxRunes]) + "…"
}

func previewText(s string, maxRunes int) string {
	return truncateText(s, maxRunes)
}
