// deploy.go 是 chisel 适配器的部署/验证/回滚/回收骨架。
//
// 层次：① 平台侧起 chisel server（authfile 0600，auth 不进命令行）→
// ② 客户端二进制经受管通道投递（优先目标侧 curl/wget 下载 DownloadURL；
// 否则经会话 WriteFile 上传）→ ③ 目标侧后台拉起（AUTH 走环境变量）→
// ④ 隧道内决定性验证（经 socks 真实 CONNECT / portfwd 真实拨测）→ alive。
// 任一失败按 RollbackSteps 逐层回滚并删台账行。
package tunnel

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/3169417664/kaiyang/db"
	"github.com/3169417664/kaiyang/session"
)

// 部署时序默认值（测试可覆盖）。
const (
	defaultStartupWait   = 2 * time.Second
	defaultCallbackWait  = 25 * time.Second
	defaultDialEvery     = 500 * time.Millisecond
	defaultVerifyTimeout = 8 * time.Second
	remoteExecWait       = 120 * time.Second
)

// Store 是隧道台账的最小接口（*db.TunnelStore 实现；测试可注入假实现）。
type Store interface {
	Create(ctx context.Context, rec *db.TunnelRecord) (int64, error)
	Get(ctx context.Context, id int64) (*db.TunnelRecord, error)
	UpdateState(ctx context.Context, id int64, state, errMsg string) error
	UpdateDeployParams(ctx context.Context, id int64, remotePID int, params json.RawMessage) error
	ListByTask(ctx context.Context, taskID int64) ([]*db.TunnelRecord, error)
	ListActive(ctx context.Context) ([]*db.TunnelRecord, error)
	Delete(ctx context.Context, id int64) error
}

// SessionSource 提供进程内活会话（*session.Registry 实现）。
type SessionSource interface {
	Get(id int64) (session.Session, bool)
}

// PlatformProcess 是平台侧隧道进程的抽象（生产为 exec.Cmd，测试注入假进程）。
type PlatformProcess interface {
	PID() int
	Kill() error
	Exited() bool
}

// StartProcess 拉起平台侧进程；测试可替换为不启动真实二进制的假实现。
type StartProcess func(path string, args []string, logPath string) (PlatformProcess, error)

// Manager 是隧道子系统运行时。
type Manager struct {
	store           Store
	sessions        SessionSource
	chiselPath      string
	suo5Path        string
	suo5PayloadsDir string
	dataDir         string

	procs     map[int64]PlatformProcess
	startProc StartProcess
	// OnListenStart/OnListenStop 是端口台账钩子（预留给端口审计）。
	OnListenStart func(port int)
	// OnStateChange 在隧道状态变化（部署成功/探活/拆除）后回调，参数是任务 ID。
	// server 用它热切换该任务级 MITM 实例的上游；nil 安全，测试可不设。
	OnStateChange func(taskID int64)

	// 测试可缩短的时序。
	StartupWait   time.Duration
	CallbackWait  time.Duration
	Suo5UpWait    time.Duration
	DialEvery     time.Duration
	VerifyTimeout time.Duration
}

// Options 是 Manager 装配输入。
type Options struct {
	Store           Store
	Sessions        SessionSource
	ChiselPath      string
	Suo5Path        string
	Suo5PayloadsDir string
	DataDir         string
	StartProcess    StartProcess
}

// NewManager 构造运行时。二进制缺失只记日志，Deploy 时返回可操作错误。
func NewManager(o Options) (*Manager, error) {
	if o.Store == nil || o.Sessions == nil {
		return nil, fmt.Errorf("tunnel.Manager 需要 store 与 sessions")
	}
	dir := filepath.Join(o.DataDir, "tunnels")
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	m := &Manager{
		store: o.Store, sessions: o.Sessions,
		chiselPath: o.ChiselPath, suo5Path: o.Suo5Path,
		suo5PayloadsDir: o.Suo5PayloadsDir, dataDir: dir,
		procs:         map[int64]PlatformProcess{},
		startProc:     o.StartProcess,
		StartupWait:   defaultStartupWait,
		CallbackWait:  defaultCallbackWait,
		Suo5UpWait:    defaultSuo5UpWait,
		DialEvery:     defaultDialEvery,
		VerifyTimeout: defaultVerifyTimeout,
	}
	if m.startProc == nil {
		m.startProc = defaultStartProcess
	}
	if o.ChiselPath != "" {
		if sum, err := fileSHA256(o.ChiselPath); err != nil {
			log.Printf("[tunnel] chisel 二进制不可读（%s）: %v —— Deploy 将报明确错误", o.ChiselPath, err)
			m.chiselPath = ""
		} else {
			log.Printf("[tunnel] chisel 二进制：%s sha256=%s", o.ChiselPath, sum)
		}
	} else {
		log.Printf("[tunnel] 未配置 chisel 二进制（settings tunnel_chisel_path / KAIYANG_CHISEL_PATH）—— tunnel_deploy 将报明确错误")
	}
	if m.suo5Path != "" {
		if sum, err := fileSHA256(m.suo5Path); err != nil {
			log.Printf("[tunnel] suo5 二进制不可读（%s）: %v", m.suo5Path, err)
			m.suo5Path = ""
		} else {
			log.Printf("[tunnel] suo5 二进制：%s sha256=%s", m.suo5Path, sum)
		}
	}
	if m.suo5PayloadsDir != "" {
		if st, err := os.Stat(m.suo5PayloadsDir); err != nil || !st.IsDir() {
			log.Printf("[tunnel] suo5 payloads 目录不可读（%s）", m.suo5PayloadsDir)
			m.suo5PayloadsDir = ""
		}
	}
	return m, nil
}

func fileSHA256(path string) (string, error) {
	f, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer f.Close()
	h := sha256.New()
	if _, err := io.Copy(h, f); err != nil {
		return "", err
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}

// ChiselPath / Suo5Path / PlanDataDir 暴露已校验路径（空 = 缺失）。
func (m *Manager) ChiselPath() string  { return m.chiselPath }
func (m *Manager) Suo5Path() string    { return m.suo5Path }
func (m *Manager) PlanDataDir() string { return m.dataDir }

// CanListen 试绑平台端口（端口分配的真实检查）。
func CanListen(port int) bool {
	ln, err := net.Listen("tcp", "0.0.0.0:"+strconv.Itoa(port))
	if err != nil {
		return false
	}
	_ = ln.Close()
	return true
}

// UsedPorts 汇总活隧道台账占用的平台端口。
func UsedPorts(recs []*db.TunnelRecord) map[int]bool {
	used := map[int]bool{}
	for _, r := range recs {
		if r.ListenPort > 0 {
			used[r.ListenPort] = true
		}
		var p Plan
		if json.Unmarshal(r.DeployParams, &p) == nil {
			if p.SocksPort > 0 {
				used[p.SocksPort] = true
			}
			if p.LocalPort > 0 {
				used[p.LocalPort] = true
			}
		}
	}
	return used
}

type execProcess struct {
	cmd  *exec.Cmd
	file *os.File
}

func (p *execProcess) PID() int { return p.cmd.Process.Pid }
func (p *execProcess) Kill() error {
	if p.cmd.Process == nil {
		return nil
	}
	return p.cmd.Process.Kill()
}
func (p *execProcess) Exited() bool {
	return p.cmd.ProcessState != nil && p.cmd.ProcessState.Exited()
}

func defaultStartProcess(path string, args []string, logPath string) (PlatformProcess, error) {
	f, err := os.OpenFile(logPath, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		return nil, err
	}
	cmd := exec.Command(path, args...)
	cmd.Stdout, cmd.Stderr = f, f
	if err := cmd.Start(); err != nil {
		_ = f.Close()
		return nil, err
	}
	p := &execProcess{cmd: cmd, file: f}
	go func() {
		_ = cmd.Wait()
		_ = f.Close()
	}()
	return p, nil
}

func (m *Manager) saveParams(ctx context.Context, id int64, p *Plan) {
	raw, err := json.Marshal(p)
	if err != nil {
		return
	}
	if err := m.store.UpdateDeployParams(ctx, id, p.RemotePID, raw); err != nil {
		log.Printf("[tunnel] 台账参数回写失败（id=%d）: %v", id, err)
	}
}

// Deploy 执行完整部署：建台账行 → 起 server → 投递客户端 → 远端拉起 →
// 决定性验证 → 标 alive；任一失败逐层回滚并删行。
func (m *Manager) Deploy(ctx context.Context, p *Plan) (*db.TunnelRecord, error) {
	if p.Adapter == AdapterSuo5 {
		return m.deploySuo5(ctx, p)
	}
	if m.chiselPath == "" {
		return nil, fmt.Errorf("chisel 二进制缺失：安装 chisel 并设置 settings tunnel_chisel_path（或 KAIYANG_CHISEL_PATH / 放入 data/tools/chisel）后重试")
	}
	if p.Kind == KindSocks && p.SocksPort <= 0 || p.Kind == KindPortfwd && p.LocalPort <= 0 {
		return nil, fmt.Errorf("计划缺入口端口（socks_port/local_port）")
	}
	sess, ok := m.sessions.Get(p.ViaSessionID)
	if !ok {
		return nil, fmt.Errorf("会话 %d 不在注册表，无法部署", p.ViaSessionID)
	}
	rec := &db.TunnelRecord{
		TaskID: p.TaskID, Kind: p.Kind, Adapter: p.Adapter,
		ListenHost: p.ListenHost, ListenPort: p.ListenPort,
		TargetHost: p.TargetHost, TargetPort: p.TargetPort,
		ViaSessionID: p.ViaSessionID, State: db.TunnelDeploying,
	}
	raw, _ := json.Marshal(p)
	rec.DeployParams = raw
	id, err := m.store.Create(ctx, rec)
	if err != nil {
		return nil, fmt.Errorf("台账落库失败: %w", err)
	}
	if err := m.deployInto(ctx, id, sess, p); err != nil {
		m.rollback(ctx, id, sess, p)
		return nil, err
	}
	if err := m.store.UpdateState(ctx, id, db.TunnelAlive, ""); err != nil {
		log.Printf("[tunnel] 状态回写失败（id=%d）: %v", id, err)
	}
	m.notifyStateChange(p.TaskID)
	return m.store.Get(ctx, id)
}

// notifyStateChange 在状态落库后通知状态变化（任务级 MITM 上游热切换）。
// 回调只做轻量重算，不阻塞这里；nil 安全。
func (m *Manager) notifyStateChange(taskID int64) {
	if m.OnStateChange != nil {
		m.OnStateChange(taskID)
	}
}

func (m *Manager) deployInto(ctx context.Context, id int64, sess session.Session, p *Plan) error {
	// 层 1：平台侧 chisel server。
	if err := os.WriteFile(p.AuthFile, []byte(p.AuthfileContent()), 0o600); err != nil {
		return fmt.Errorf("层 server_process: authfile 写入失败: %w", err)
	}
	proc, err := m.startProc(m.chiselPath, p.ServerArgs, p.ServerLog)
	if err != nil {
		return fmt.Errorf("层 server_process: 启动失败: %w", err)
	}
	p.ServerPID = proc.PID()
	m.procs[id] = proc
	m.saveParams(ctx, id, p)
	if m.OnListenStart != nil {
		m.OnListenStart(p.ListenPort)
	}
	if m.StartupWait > 0 {
		time.Sleep(m.StartupWait)
	}
	if proc.Exited() {
		return fmt.Errorf("层 server_process: chisel server 秒退（日志 %s）", p.ServerLog)
	}

	// 层 2：客户端二进制投递。
	if err := m.deliver(ctx, sess, p); err != nil {
		return fmt.Errorf("层 remote_binary: %w", err)
	}
	m.saveParams(ctx, id, p)

	// 层 3：目标侧后台拉起（AUTH 走环境变量，不进 ps cmdline）。
	pid, err := m.spawnRemote(ctx, sess, p)
	if err != nil {
		return fmt.Errorf("层 remote_process: %w", err)
	}
	p.RemotePID = pid
	m.saveParams(ctx, id, p)

	// 层 4：隧道内决定性验证。
	if err := m.verify(ctx, sess, p); err != nil {
		return fmt.Errorf("层 verify: %w", err)
	}
	return nil
}

// deliver 投递客户端二进制：优先目标侧下载 DownloadURL，否则经会话上传。
func (m *Manager) deliver(ctx context.Context, sess session.Session, p *Plan) error {
	if _, _, err := sess.Exec(ctx, "mkdir -p "+shellQuote(p.RemoteDir), ProbeTimeout); err != nil {
		return fmt.Errorf("远端目录创建失败: %w", err)
	}
	if strings.TrimSpace(p.DownloadURL) != "" {
		dl := fmt.Sprintf(`(curl -fsSL -m 90 %s -o %s 2>/dev/null || wget -q -T 90 -O %s %s 2>/dev/null) && echo KAIYANG_DL_OK || echo KAIYANG_DL_FAIL`,
			shellQuote(p.DownloadURL), shellQuote(p.RemoteBin), shellQuote(p.RemoteBin), shellQuote(p.DownloadURL))
		stdout, _, err := sess.Exec(ctx, dl, remoteExecWait)
		if err == nil && strings.Contains(stdout, "KAIYANG_DL_OK") {
			return m.chmodRemote(ctx, sess, p)
		}
		log.Printf("[tunnel] 目标直接下载失败，回退会话上传（%s）", p.RemoteDir)
	}
	data, err := os.ReadFile(m.chiselPath)
	if err != nil {
		return fmt.Errorf("读取本地 chisel 失败: %w", err)
	}
	if err := sess.WriteFile(ctx, p.RemoteBin, data); err != nil {
		return fmt.Errorf("会话上传失败: %w", err)
	}
	return m.chmodRemote(ctx, sess, p)
}

func (m *Manager) chmodRemote(ctx context.Context, sess session.Session, p *Plan) error {
	stdout, _, err := sess.Exec(ctx, "chmod +x "+shellQuote(p.RemoteBin)+" && echo KAIYANG_CHMOD_OK || echo KAIYANG_CHMOD_FAIL", ProbeTimeout)
	if err != nil {
		return fmt.Errorf("chmod 执行失败: %w", err)
	}
	if !strings.Contains(stdout, "KAIYANG_CHMOD_OK") {
		return fmt.Errorf("chmod 失败（目标可能 noexec 挂载 /tmp）: %s", detailOf(stdout))
	}
	return nil
}

// spawnRemote 远端后台拉起 client，经哨兵取回真实 pid。
func (m *Manager) spawnRemote(ctx context.Context, sess session.Session, p *Plan) (int, error) {
	spawn := fmt.Sprintf(`cd %s && setsid env AUTH=%s nohup ./ch %s > %s 2>&1 < /dev/null & echo KAIYANG_PID=$!`,
		shellQuote(p.RemoteDir), shellQuote(p.AuthUser+":"+p.AuthPass),
		strings.Join(p.ClientArgs, " "), shellQuote(p.RemoteLog))
	stdout, _, err := sess.Exec(ctx, spawn, ProbeTimeout)
	if err != nil {
		return 0, fmt.Errorf("拉起命令失败: %w", err)
	}
	_, after, found := strings.Cut(stdout, "KAIYANG_PID=")
	if !found {
		return 0, fmt.Errorf("未取到远端 pid（哨兵缺失）: %s", detailOf(stdout))
	}
	fields := strings.Fields(after)
	if len(fields) == 0 {
		return 0, fmt.Errorf("远端 pid 解析失败: %s", detailOf(stdout))
	}
	pid, err := strconv.Atoi(strings.TrimSpace(fields[0]))
	if err != nil || pid <= 0 {
		return 0, fmt.Errorf("远端 pid 非法 %q", fields[0])
	}
	return pid, nil
}

// verify 等回连入口起来后做决定性验证：入口 accept ≠ 隧道可承载。
func (m *Manager) verify(ctx context.Context, sess session.Session, p *Plan) error {
	entry := p.EntryAddr()
	deadline := time.Now().Add(m.CallbackWait)
	up := false
	for time.Now().Before(deadline) {
		conn, err := net.DialTimeout("tcp", entry, m.DialEvery)
		if err == nil {
			_ = conn.Close()
			up = true
			break
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(m.DialEvery):
		}
	}
	if !up {
		return fmt.Errorf("等待回连超时（%v 内 %s 未监听；可能出网被拦/端口白名单）", m.CallbackWait, entry)
	}
	switch p.Kind {
	case KindSocks:
		cands := []string{}
		if p.VerifyAddr != "" {
			cands = append(cands, p.VerifyAddr)
		}
		if p.PlatformAddr != "" {
			cands = append(cands, p.PlatformAddr)
		}
		var lastErr error
		for _, addr := range cands {
			if addr == "" {
				continue
			}
			if err := DialSocks5(entry, addr, m.VerifyTimeout); err != nil {
				lastErr = err
				continue
			}
			return nil
		}
		if lastErr != nil {
			return fmt.Errorf("经 socks5 拨测全部候选失败（入口起≠隧道通）: %w", lastErr)
		}
		return fmt.Errorf("socks 缺少决定性验证目标（verify_addr/platform_addr 均为空）")
	case KindPortfwd:
		pre := fmt.Sprintf(`bash -c 'timeout 5 bash -c "</dev/tcp/%s/%d"' 2>/dev/null && echo KAIYANG_PRE_OK || echo KAIYANG_PRE_FAIL`,
			p.TargetHost, p.TargetPort)
		stdout, _, err := sess.Exec(ctx, pre, ProbeTimeout)
		if err != nil || !strings.Contains(stdout, "KAIYANG_PRE_OK") {
			return fmt.Errorf("目标侧预检 %s:%d 不可达（从立足点实测）: %s", p.TargetHost, p.TargetPort, detailOf(stdout))
		}
		conn, err := net.DialTimeout("tcp", entry, m.VerifyTimeout)
		if err != nil {
			return fmt.Errorf("经隧道访问 %s 失败: %w", entry, err)
		}
		_ = conn.SetDeadline(time.Now().Add(3 * time.Second))
		_, _ = conn.Write([]byte("\r\n"))
		_ = conn.Close()
	}
	return nil
}

// HealthReport 是 POST /api/tunnels/{id}/probe 的结果。
type HealthReport struct {
	TunnelID   int64  `json:"tunnel_id"`
	State      string `json:"state"`
	Entry      string `json:"entry"`
	EntryOK    bool   `json:"entry_ok"`
	DecisiveOK bool   `json:"decisive_ok"`
	Decisive   string `json:"decisive,omitempty"`
	Error      string `json:"error,omitempty"`
}

// Probe 探活一条隧道：进程/入口/隧道内决定性拨测；失败标 error。
func (m *Manager) Probe(ctx context.Context, id int64) (*HealthReport, error) {
	rec, err := m.store.Get(ctx, id)
	if err != nil {
		return nil, err
	}
	if rec == nil {
		return nil, fmt.Errorf("隧道 %d 不存在", id)
	}
	var p Plan
	_ = json.Unmarshal(rec.DeployParams, &p)
	rep := &HealthReport{TunnelID: id, State: rec.State, Entry: p.EntryAddr()}
	if rec.State == db.TunnelStopped {
		rep.Error = "隧道已 teardown"
		return rep, nil
	}
	proc := m.procs[id]
	if proc != nil && proc.Exited() {
		rep.Error = fmt.Sprintf("平台侧进程 pid %d 已退出", proc.PID())
	} else {
		conn, derr := net.DialTimeout("tcp", rep.Entry, m.DialEvery)
		if derr != nil {
			rep.Error = fmt.Sprintf("隧道入口 %s 不可连: %v", rep.Entry, derr)
		} else {
			_ = conn.Close()
			rep.EntryOK = true
			if p.Kind == KindSocks && (p.VerifyAddr != "" || p.PlatformAddr != "") {
				target := p.VerifyAddr
				if target == "" {
					target = p.PlatformAddr
				}
				var verr error
				if p.Adapter == AdapterSuo5 {
					verr = DialSocks5Auth(rep.Entry, target, p.AuthUser, p.AuthPass, m.VerifyTimeout)
				} else {
					verr = DialSocks5(rep.Entry, target, m.VerifyTimeout)
				}
				if verr != nil {
					rep.Error = "决定性拨测失败: " + verr.Error()
				} else {
					rep.DecisiveOK = true
					rep.Decisive = "socks5 CONNECT " + target
				}
			} else if p.Kind == KindPortfwd {
				conn, derr := net.DialTimeout("tcp", rep.Entry, m.VerifyTimeout)
				if derr != nil {
					rep.Error = "转发入口拨测失败: " + derr.Error()
				} else {
					_ = conn.Close()
					rep.DecisiveOK = true
					rep.Decisive = "tcp dial " + rep.Entry
				}
			}
		}
	}
	if rep.Error != "" {
		_ = m.store.UpdateState(ctx, id, db.TunnelError, rep.Error)
		rep.State = db.TunnelError
	} else {
		_ = m.store.UpdateState(ctx, id, db.TunnelAlive, "")
		rep.State = db.TunnelAlive
	}
	m.notifyStateChange(rec.TaskID)
	return rep, nil
}

// Teardown 回收一条隧道：远端进程/文件 → 平台进程 → authfile → state=stopped。
// 幂等：已 stopped 直接返回。
func (m *Manager) Teardown(ctx context.Context, id int64) error {
	rec, err := m.store.Get(ctx, id)
	if err != nil {
		return err
	}
	if rec == nil {
		return fmt.Errorf("隧道 %d 不存在", id)
	}
	if rec.State == db.TunnelStopped {
		return nil
	}
	var p Plan
	_ = json.Unmarshal(rec.DeployParams, &p)
	if p.Adapter == AdapterSuo5 {
		if sess, ok := m.sessions.Get(p.ViaSessionID); ok {
			m.removePayload(ctx, sess, &p)
		}
		m.killServer(id, &p)
		err = m.store.UpdateState(ctx, id, db.TunnelStopped, "")
		m.notifyStateChange(rec.TaskID)
		return err
	}
	if p.RemotePID > 0 {
		if sess, ok := m.sessions.Get(p.ViaSessionID); ok {
			m.killRemote(ctx, sess, &p)
			if p.RemoteDir != "" {
				_, _, _ = sess.Exec(ctx, "rm -rf "+shellQuote(p.RemoteDir), ProbeTimeout)
			}
		} else {
			log.Printf("[tunnel] Teardown: 会话 %d 不在注册表，远端 pid %d 无法经会话清理", p.ViaSessionID, p.RemotePID)
		}
	}
	m.killServer(id, &p)
	if p.AuthFile != "" {
		_ = os.Remove(p.AuthFile)
	}
	err = m.store.UpdateState(ctx, id, db.TunnelStopped, "")
	m.notifyStateChange(rec.TaskID)
	return err
}

// Cleanup 回收一批隧道（任务删除/进程退出时用）。taskID=0 收全部未终结。
func (m *Manager) Cleanup(ctx context.Context, taskID int64) {
	var recs []*db.TunnelRecord
	var err error
	if taskID > 0 {
		recs, err = m.store.ListByTask(ctx, taskID)
	} else {
		recs, err = m.store.ListActive(ctx)
	}
	if err != nil {
		log.Printf("[tunnel] Cleanup 读台账失败: %v", err)
		return
	}
	for _, r := range recs {
		if r.State == db.TunnelStopped {
			continue
		}
		if err := m.Teardown(ctx, r.ID); err != nil {
			log.Printf("[tunnel] Cleanup 隧道 %d 失败: %v", r.ID, err)
		}
	}
}

// OccupiedPorts 汇总未终结隧道占用的平台端口。
func (m *Manager) OccupiedPorts(ctx context.Context) (map[int]bool, error) {
	recs, err := m.store.ListActive(ctx)
	if err != nil {
		return nil, err
	}
	return UsedPorts(recs), nil
}

// TaskRecords / ActiveRecords 是台账读接口。
func (m *Manager) TaskRecords(ctx context.Context, taskID int64) ([]*db.TunnelRecord, error) {
	return m.store.ListByTask(ctx, taskID)
}

func (m *Manager) ActiveRecords(ctx context.Context) ([]*db.TunnelRecord, error) {
	return m.store.ListActive(ctx)
}

// rollback 按层回滚（best-effort，每层失败只记日志继续收），最后删台账行。
func (m *Manager) rollback(ctx context.Context, id int64, sess session.Session, p *Plan) {
	log.Printf("[tunnel] 部署失败逐层回滚（id=%d）", id)
	if p.RemotePID > 0 {
		m.killRemote(ctx, sess, p)
	}
	if p.RemoteDir != "" {
		_, _, _ = sess.Exec(ctx, "rm -rf "+shellQuote(p.RemoteDir), ProbeTimeout)
	}
	m.killServer(id, p)
	if p.AuthFile != "" {
		_ = os.Remove(p.AuthFile)
	}
	if err := m.store.Delete(ctx, id); err != nil {
		log.Printf("[tunnel] 台账行删除失败（id=%d）: %v", id, err)
	}
}

// killRemote 经会话杀目标侧进程：先 kill -0 并核对 /proc/<pid>/cmdline，
// 防 pid 复用误杀。
func (m *Manager) killRemote(ctx context.Context, sess session.Session, p *Plan) {
	chk := fmt.Sprintf(`kill -0 %d 2>/dev/null && tr '\0' ' ' < /proc/%d/cmdline 2>/dev/null || echo KAIYANG_NO_PROC`, p.RemotePID, p.RemotePID)
	stdout, _, err := sess.Exec(ctx, chk, ProbeTimeout)
	if err != nil || strings.Contains(stdout, "KAIYANG_NO_PROC") {
		return
	}
	if !strings.Contains(stdout, p.RemoteBin) && !strings.Contains(stdout, "/ch ") {
		log.Printf("[tunnel] 远端 pid %d 命令行不含 %s（可能 pid 复用），跳过 kill", p.RemotePID, p.RemoteBin)
		return
	}
	_, _, _ = sess.Exec(ctx, fmt.Sprintf("kill %d 2>/dev/null; sleep 1; kill -9 %d 2>/dev/null", p.RemotePID, p.RemotePID), ProbeTimeout)
}

// killServer 杀平台侧进程（优先本进程台账句柄）。
func (m *Manager) killServer(id int64, p *Plan) {
	if proc, ok := m.procs[id]; ok {
		_ = proc.Kill()
		delete(m.procs, id)
		return
	}
	if p.ServerPID > 0 {
		if proc, err := os.FindProcess(p.ServerPID); err == nil {
			_ = proc.Kill()
		}
	}
}

// shellQuote 用单引号包住任意值，内部单引号按 POSIX 方式转义。
func shellQuote(s string) string {
	return "'" + strings.ReplaceAll(s, "'", `'\''`) + "'"
}
