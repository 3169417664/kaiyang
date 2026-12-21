// tunnel_api.go：多层代理隧道的 server 装配与 HTTP 控制面（ARTEX 0.4.8 移植）。
//
// 运行时职责：
//   - 部署前硬校验：会话属于本任务、会话资产在 task_scope 内、portfwd 目标
//     在 task_scope 内；
//   - 端口池分配（settings tunnel_port_range）与真实可绑检查；
//   - 调 tunnel.Manager 完成部署/探活/回收；
//   - MITM 上游热切换未实现（TODO）：只把 socks 入口写进工具结果/fact。
package server

import (
	"context"
	"encoding/json"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/3169417664/kaiyang/agent"
	"github.com/3169417664/kaiyang/db"
	"github.com/3169417664/kaiyang/tunnel"
)

// tunnelRuntime 是 agent.TunnelRuntime 的 server 实现。
type tunnelRuntime struct {
	pg              *db.DB
	store           *db.TunnelStore
	sessions        *db.SessionStore
	assets          *db.AssetStore
	mgr             *tunnel.Manager
	portRange       string
	resolveCallback func() string
}

// initTunnels 初始化隧道子系统（依赖 PG + 会话子系统）。失败只记录，不阻塞启动；
// 所有 /api/tunnels 与 tunnel_* 工具返回「未启用」。
func (s *Server) initTunnels() {
	if s.tunnels != nil || s.m == nil || s.m.pg == nil || s.sessions == nil {
		return
	}
	if err := s.m.pg.EnsureTunnelTables(); err != nil {
		log.Printf("[tunnel] 建表失败（隧道子系统不可用）: %v", err)
		return
	}
	chiselPath := resolveTunnelBinary(s.m.pg, "tunnel_chisel_path", "KAIYANG_CHISEL_PATH",
		filepath.Join(s.dataDir, "tools", "chisel"))
	suo5Path := resolveTunnelBinary(s.m.pg, "tunnel_suo5_path", "KAIYANG_SUO5_PATH",
		filepath.Join(s.dataDir, "tools", "suo5"))
	payloadsDir := resolveTunnelDir(s.m.pg, "tunnel_suo5_payloads_dir", "KAIYANG_SUO5_PAYLOADS_DIR",
		filepath.Join(s.dataDir, "tools", "suo5-payloads"))
	portRange, ok, _ := s.m.pg.GetSetting("tunnel_port_range")
	if !ok || strings.TrimSpace(portRange) == "" {
		portRange = tunnel.DefaultPortRange
	}

	mgr, err := tunnel.NewManager(tunnel.Options{
		Store:           db.NewTunnelStore(s.m.pg),
		Sessions:        s.sessions.reg,
		ChiselPath:      chiselPath,
		Suo5Path:        suo5Path,
		Suo5PayloadsDir: payloadsDir,
		DataDir:         s.dataDir,
	})
	if err != nil {
		log.Printf("[tunnel] 初始化失败（隧道子系统不可用）: %v", err)
		return
	}
	// 隧道状态变化（部署/探活/拆除）→ 对应任务 MITM 上游热切换。无实例时
	// Refresh 是 no-op（懒建语义），不会因为台账变化凭空建代理。
	mgr.OnStateChange = func(taskID int64) {
		s.m.RefreshTaskProxy(s.ctx, taskID)
	}
	rt := &tunnelRuntime{
		pg: s.m.pg, store: db.NewTunnelStore(s.m.pg),
		sessions: db.NewSessionStore(s.m.pg), assets: s.m.Assets(),
		mgr: mgr, portRange: strings.TrimSpace(portRange),
		resolveCallback: func() string {
			return s.ResolveConnectBack(0).LHOST
		},
	}
	s.tunnels = rt
	agent.SetTunnelRuntime(rt)

	// 平台重启会丢平台侧进程句柄：deploying 行标 error，提示 probe/teardown。
	// alive 行保留（远端 client 可能仍在重连），探活会给出真实结论。
	recs, err := rt.mgr.ActiveRecords(s.ctx)
	if err == nil {
		for _, rec := range recs {
			if rec.State == db.TunnelDeploying {
				_ = rt.store.UpdateState(s.ctx, rec.ID, db.TunnelError, "平台重启中断部署，请 probe/teardown")
			}
		}
	}
	log.Printf("[tunnel] 隧道子系统已启用：port_range=%s chisel=%q", rt.portRange, chiselPath)
}

// resolveTunnelBinary 依次取环境变量 → settings → data/tools 默认 → PATH。
func resolveTunnelBinary(pg *db.DB, setting, env, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(env)); v != "" {
		return v
	}
	if v, ok, err := pg.GetSetting(setting); err == nil && ok && strings.TrimSpace(v) != "" {
		return strings.TrimSpace(v)
	}
	if st, err := os.Stat(fallback); err == nil && !st.IsDir() {
		return fallback
	}
	if p, err := exec.LookPath(filepath.Base(fallback)); err == nil {
		return p
	}
	return ""
}

func resolveTunnelDir(pg *db.DB, setting, env, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(env)); v != "" {
		return v
	}
	if v, ok, err := pg.GetSetting(setting); err == nil && ok && strings.TrimSpace(v) != "" {
		return strings.TrimSpace(v)
	}
	return fallback
}

// ---------------- agent.TunnelRuntime 实现 ----------------

func (rt *tunnelRuntime) DeployTunnel(ctx context.Context, req agent.TunnelDeployRequest, actor string) (*agent.TunnelView, error) {
	kind := strings.ToLower(strings.TrimSpace(req.Kind))
	if kind != tunnel.KindSocks && kind != tunnel.KindPortfwd {
		return nil, fmt.Errorf("kind 只能是 socks 或 portfwd")
	}
	adapter := strings.ToLower(strings.TrimSpace(req.Adapter))
	if adapter == "" {
		adapter = tunnel.AdapterChisel
	}
	switch adapter {
	case tunnel.AdapterChisel:
	case tunnel.AdapterSuo5:
		if kind != tunnel.KindSocks {
			return nil, fmt.Errorf("suo5 仅支持 kind=socks（HTTP 隧道）；单端口转发请用 adapter=chisel")
		}
	default:
		return nil, fmt.Errorf("不支持的 adapter %q（仅 chisel / suo5）", adapter)
	}
	if req.TaskID <= 0 {
		return nil, fmt.Errorf("task_id 必填")
	}
	if req.ViaSessionID <= 0 {
		return nil, fmt.Errorf("via_session_id 必填")
	}
	rec, err := rt.sessions.Get(ctx, req.ViaSessionID)
	if err != nil {
		return nil, fmt.Errorf("读取会话失败: %w", err)
	}
	if rec == nil {
		return nil, fmt.Errorf("会话 #%d 不存在", req.ViaSessionID)
	}
	if rec.TaskID != req.TaskID {
		return nil, fmt.Errorf("会话 #%d 属于任务 #%d，不属于当前任务 #%d", rec.ID, rec.TaskID, req.TaskID)
	}
	if rec.AssetID <= 0 {
		return nil, fmt.Errorf("会话 #%d 未关联资产，无法校验 task_scope", rec.ID)
	}
	if err := rt.checkAssetScope(req.TaskID, rec.AssetID); err != nil {
		return nil, err
	}
	if kind == tunnel.KindPortfwd {
		if err := rt.checkHostScope(req.TaskID, req.TargetHost); err != nil {
			return nil, err
		}
	}

	min, max, err := tunnel.ParsePortRange(rt.portRange)
	if err != nil {
		return nil, err
	}
	used, err := rt.mgr.OccupiedPorts(ctx)
	if err != nil {
		return nil, fmt.Errorf("读取端口占用失败: %w", err)
	}
	var plan *tunnel.Plan
	if adapter == tunnel.AdapterSuo5 {
		if strings.TrimSpace(rec.URL) == "" {
			return nil, fmt.Errorf("会话 #%d 未记录 webshell URL，无法部署 suo5（请重新登记会话）", rec.ID)
		}
		plan, err = tunnel.PlanSuo5(&tunnel.Suo5PlanOpts{
			TaskID: req.TaskID, ViaSessionID: req.ViaSessionID,
			ShellURL: rec.URL, SessionKind: rec.Kind,
			VerifyAddr: req.VerifyAddr,
			PortMin:    min, PortMax: max, UsedPorts: used, CanListen: tunnel.CanListen,
			DataDir: rt.mgr.PlanDataDir(),
		})
	} else {
		cbHost := rt.resolveCallback()
		if strings.TrimSpace(cbHost) == "" {
			return nil, fmt.Errorf("无法解析平台回连地址（ResolveConnectBack 为空）")
		}
		base := tunnel.PlanOpts{
			TaskID: req.TaskID, ViaSessionID: req.ViaSessionID,
			ListenHost: req.ListenHost, CallbackHost: cbHost,
			TargetHost: req.TargetHost, TargetPort: req.TargetPort,
			VerifyAddr: req.VerifyAddr,
			PortMin:    min, PortMax: max, UsedPorts: used, CanListen: tunnel.CanListen,
			DataDir: rt.mgr.PlanDataDir(),
		}
		if kind == tunnel.KindSocks {
			plan, err = tunnel.PlanSocks(&base)
		} else {
			plan, err = tunnel.PlanPortfwd(&base)
		}
	}
	if err != nil {
		return nil, err
	}
	out, err := rt.mgr.Deploy(ctx, plan)
	if err != nil {
		return nil, err
	}
	view := rt.view(ctx, out)
	return &view, nil
}

func (rt *tunnelRuntime) ListTunnels(ctx context.Context, taskID int64) ([]agent.TunnelView, error) {
	if taskID <= 0 {
		return nil, fmt.Errorf("task_id 必填（隧道台账按任务隔离）")
	}
	recs, err := rt.store.ListByTask(ctx, taskID)
	if err != nil {
		return nil, err
	}
	out := make([]agent.TunnelView, 0, len(recs))
	for _, rec := range recs {
		out = append(out, rt.view(ctx, rec))
	}
	return out, nil
}

func (rt *tunnelRuntime) ProbeTunnel(ctx context.Context, id, taskID int64, actor string) (*agent.TunnelProbeResult, error) {
	rec, err := rt.loadOwned(ctx, id, taskID)
	if err != nil {
		return nil, err
	}
	sess, err := rt.sessions.Get(ctx, rec.ViaSessionID)
	if err != nil {
		return nil, fmt.Errorf("读取会话失败: %w", err)
	}
	if sess == nil {
		return nil, fmt.Errorf("会话 #%d 不存在，无法校验 task_scope", rec.ViaSessionID)
	}
	if err := rt.checkAssetScope(rec.TaskID, sess.AssetID); err != nil {
		return nil, err
	}
	rep, err := rt.mgr.Probe(ctx, id)
	if err != nil {
		return nil, err
	}
	return &agent.TunnelProbeResult{
		TunnelID: rep.TunnelID, State: rep.State, Entry: rep.Entry,
		EntryOK: rep.EntryOK, DecisiveOK: rep.DecisiveOK,
		Decisive: rep.Decisive, Error: rep.Error,
	}, nil
}

func (rt *tunnelRuntime) TeardownTunnel(ctx context.Context, id, taskID int64, actor string) error {
	// 回收是清理动作：只校验任务归属，不因 scope 被移除而拒绝，避免留下
	// 远端进程/平台监听。部署与探活才做 task_scope 硬校验。
	if _, err := rt.loadOwned(ctx, id, taskID); err != nil {
		return err
	}
	return rt.mgr.Teardown(ctx, id)
}

func (rt *tunnelRuntime) loadOwned(ctx context.Context, id, taskID int64) (*db.TunnelRecord, error) {
	if taskID <= 0 {
		return nil, fmt.Errorf("task_id 必填")
	}
	rec, err := rt.store.Get(ctx, id)
	if err != nil {
		return nil, err
	}
	if rec == nil {
		return nil, fmt.Errorf("隧道 #%d 不存在", id)
	}
	if rec.TaskID != taskID {
		return nil, fmt.Errorf("隧道 #%d 属于任务 #%d，不属于当前任务 #%d", rec.ID, rec.TaskID, taskID)
	}
	return rec, nil
}

func (rt *tunnelRuntime) checkAssetScope(taskID, assetID int64) error {
	if rt.assets == nil {
		return fmt.Errorf("资产库未就绪，无法校验 task_scope")
	}
	got, err := rt.assets.GetByIDsInScope(taskID, []int64{assetID})
	if err != nil {
		return fmt.Errorf("校验 task_scope 失败: %w", err)
	}
	if len(got) == 0 {
		return fmt.Errorf("会话资产 #%d 不在任务 #%d 的 task_scope 内，拒绝部署/探活", assetID, taskID)
	}
	return nil
}

// checkHostScope 校验 portfwd 目标在 task_scope 内。company 类 scope 需要先
// 解析为公司资产集合，当前未实现——保守拒绝并给出可操作提示（不静默放行）。
func (rt *tunnelRuntime) checkHostScope(taskID int64, hostport string) error {
	host := strings.TrimSpace(hostport)
	if h, _, err := net.SplitHostPort(host); err == nil {
		host = h
	}
	if host == "" {
		return fmt.Errorf("portfwd 需要 target_host")
	}
	scopes, err := rt.assets.ListTaskScope(taskID)
	if err != nil {
		return fmt.Errorf("读取 task_scope 失败: %w", err)
	}
	allowed := false
	companyOnly := false
	for _, sc := range scopes {
		// 只有运营者批准的范围才参与授权判定；pending/coverage/rejected 不放行。
		if sc.State != "" && sc.State != db.StateScopeApproved {
			continue
		}
		if matchScopeHost(sc, host) {
			allowed = true
			break
		}
		if sc.Kind == "company" {
			companyOnly = true
		}
	}
	if allowed {
		return nil
	}
	if companyOnly {
		return fmt.Errorf("目标 %s 不在可匹配 scope 内；任务仅有 company 类 scope，公司→资产展开尚未实现（TODO），请显式添加 ip/cidr/domain scope", host)
	}
	return fmt.Errorf("目标 %s 不在任务 #%d 的 task_scope 内，拒绝部署 portfwd", host, taskID)
}

// matchScopeHost 做保守匹配：ip/cidr 精确或包含；domain/subdomain/root_domain
// 按后缀匹配（api.example.com 命中 example.com，但 notexample.com 不命中）。
func matchScopeHost(sc db.TaskScope, host string) bool {
	h := strings.ToLower(strings.TrimSpace(host))
	if h == "" {
		return false
	}
	ip := net.ParseIP(h)
	switch sc.Kind {
	case "ip":
		if ip != nil && sc.Net != "" {
			if sip := net.ParseIP(strings.TrimSpace(sc.Net)); sip != nil {
				return sip.Equal(ip)
			}
			if _, n, err := net.ParseCIDR(strings.TrimSpace(sc.Net)); err == nil && n.Contains(ip) {
				return true
			}
		}
		v := strings.ToLower(strings.TrimSpace(sc.Value))
		if vh := strings.TrimSpace(v); vh != "" {
			if vh == h {
				return true
			}
			if ip != nil {
				if sip := net.ParseIP(vh); sip != nil {
					return sip.Equal(ip)
				}
			}
		}
	case "cidr":
		netStr := strings.TrimSpace(sc.Net)
		if netStr == "" {
			netStr = strings.TrimSpace(sc.Value)
		}
		if ip != nil && netStr != "" {
			if _, n, err := net.ParseCIDR(netStr); err == nil {
				return n.Contains(ip)
			}
		}
	case "root_domain", "subdomain", "domain":
		d := strings.TrimPrefix(strings.ToLower(strings.TrimSpace(sc.Domain)), ".")
		if d == "" {
			d = strings.TrimPrefix(strings.ToLower(strings.TrimSpace(sc.Value)), ".")
		}
		d = strings.TrimPrefix(d, "*.")
		if d == "" || ip != nil {
			return false
		}
		return h == d || strings.HasSuffix(h, "."+d)
	}
	return false
}

func (rt *tunnelRuntime) view(ctx context.Context, rec *db.TunnelRecord) agent.TunnelView {
	var p tunnel.Plan
	_ = json.Unmarshal(rec.DeployParams, &p)
	v := agent.TunnelView{
		ID: rec.ID, TaskID: rec.TaskID, Kind: rec.Kind, Adapter: rec.Adapter,
		ListenHost: rec.ListenHost, ListenPort: rec.ListenPort,
		TargetHost: rec.TargetHost, TargetPort: rec.TargetPort,
		ViaSessionID: rec.ViaSessionID, State: rec.State, Error: rec.Error,
		CreatedAt: rec.CreatedAt.Format(time.RFC3339),
	}
	if p.SocksPort > 0 || p.LocalPort > 0 {
		v.Entry = p.EntryAddr()
	}
	if sess, err := rt.sessions.Get(ctx, rec.ViaSessionID); err == nil && sess != nil {
		v.ViaAssetID = sess.AssetID
	}
	return v
}

// ---------------- HTTP 控制面 ----------------

// GET /api/tunnels?task_id=
func (s *Server) listTunnels(w http.ResponseWriter, r *http.Request) {
	if s.pg(w) == nil {
		return
	}
	rt := s.tunnels
	if rt == nil {
		writeErr(w, http.StatusServiceUnavailable, "隧道子系统未启用（数据库或会话子系统不可用）")
		return
	}
	taskID := parseTaskIDQuery(r)
	if taskID <= 0 {
		writeErr(w, http.StatusBadRequest, "task_id 必填（隧道台账按任务隔离）")
		return
	}
	items, err := rt.ListTunnels(r.Context(), taskID)
	if err != nil {
		writeInternalError(w, "tunnel", err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"tunnels": items, "count": len(items)})
}

// POST /api/tunnels —— 部署（与 tunnel_deploy 工具同一运行时）。
func (s *Server) createTunnel(w http.ResponseWriter, r *http.Request) {
	if s.pg(w) == nil {
		return
	}
	rt := s.tunnels
	if rt == nil {
		writeErr(w, http.StatusServiceUnavailable, "隧道子系统未启用（数据库或会话子系统不可用）")
		return
	}
	var req agent.TunnelDeployRequest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid json: "+err.Error())
		return
	}
	view, err := rt.DeployTunnel(r.Context(), req, "http")
	if err != nil {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"tunnel": view})
}

// POST /api/tunnels/{id}/probe
func (s *Server) probeTunnel(w http.ResponseWriter, r *http.Request) {
	if s.pg(w) == nil {
		return
	}
	rt := s.tunnels
	if rt == nil {
		writeErr(w, http.StatusServiceUnavailable, "隧道子系统未启用（数据库或会话子系统不可用）")
		return
	}
	id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
	if err != nil || id <= 0 {
		writeErr(w, http.StatusBadRequest, "非法隧道 id")
		return
	}
	taskID := parseTaskIDAny(w, r)
	if taskID <= 0 {
		return
	}
	res, err := rt.ProbeTunnel(r.Context(), id, taskID, "http")
	if err != nil {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, res)
}

// POST /api/tunnels/{id}/teardown
func (s *Server) teardownTunnel(w http.ResponseWriter, r *http.Request) {
	if s.pg(w) == nil {
		return
	}
	rt := s.tunnels
	if rt == nil {
		writeErr(w, http.StatusServiceUnavailable, "隧道子系统未启用（数据库或会话子系统不可用）")
		return
	}
	id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
	if err != nil || id <= 0 {
		writeErr(w, http.StatusBadRequest, "非法隧道 id")
		return
	}
	taskID := parseTaskIDAny(w, r)
	if taskID <= 0 {
		return
	}
	if err := rt.TeardownTunnel(r.Context(), id, taskID, "http"); err != nil {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"tunnel_id": id, "state": db.TunnelStopped})
}

func parseTaskIDQuery(r *http.Request) int64 {
	v := strings.TrimSpace(r.URL.Query().Get("task_id"))
	if v == "" {
		return 0
	}
	n, _ := strconv.ParseInt(v, 10, 64)
	return n
}

// parseTaskIDAny 允许 task_id 走 query 或 JSON body（probe/teardown 都可能只带
// 路径 id）。body 读取失败不报错——query 优先。
func parseTaskIDAny(w http.ResponseWriter, r *http.Request) int64 {
	if n := parseTaskIDQuery(r); n > 0 {
		return n
	}
	var body struct {
		TaskID int64 `json:"task_id"`
	}
	if r.Body != nil {
		_ = json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<16)).Decode(&body)
	}
	if body.TaskID > 0 {
		return body.TaskID
	}
	writeErr(w, http.StatusBadRequest, "task_id 必填（query 或 JSON body）")
	return 0
}
