// taskproxy.go 每任务 MITM 上游热切换（移植自 ARTEX 0.4.8 taskproxy.go）。
//
// 每个任务懒建一个独立 traffic.Traffic（MITM）实例，目录
// data/traffic-tasks/<taskID>；上游 = 该任务最新 alive socks 隧道入口，无可用
// 隧道时回落全局出口代理（global_proxy）或直连。worker 的 Bash/job/原生 HTTP
// 出口经任务实例，因此录制留痕链不断：worker → 任务 MITM（本地录制）→ socks5
// 隧道 → 内网目标。
//
// 关键约束（spike 结论）：
//   - 多实例共存必须避免 CA 首建竞争 → 全部实例共享 data/traffic/_ca，由
//     traffic.OpenWithCARoot 串行化创建；各实例的索引/抓包树仍独立。
//   - 上游热切换用 SetUpstreamProxy（实例字段、原子生效），隧道新增/死亡/重拉
//     只换上游，不重建实例（tunnel.Manager.OnStateChange → Refresh）。
//   - 实例生命周期跟随任务：删除/归档 CloseTask，进程退出 Close；重启后不自动
//     恢复实例（懒建，隧道状态由探活负责）。
package server

import (
	"context"
	"encoding/json"
	"log"
	"net"
	"path/filepath"
	"strconv"
	"strings"
	"sync"

	"github.com/3169417664/kaiyang/db"
	"github.com/3169417664/kaiyang/traffic"
	"github.com/3169417664/kaiyang/tunnel"
)

// DefaultTaskProxyPortRange 是任务级 MITM 实例的默认端口池（settings
// task_proxy_port_range 可覆盖）。与隧道默认池 20000-21000 不重叠。
const DefaultTaskProxyPortRange = "21100-21199"

// tunnelLister 是任务隧道台账的最小读接口（*db.TunnelStore 满足；测试可注入）。
type tunnelLister interface {
	ListByTask(ctx context.Context, taskID int64) ([]*db.TunnelRecord, error)
}

// taskProxyConn 是任务级 MITM 实例的最小接口（*traffic.Traffic 满足；测试可
// 注入假实例验证上游热切换，不依赖真实监听/CA 生成）。
type taskProxyConn interface {
	ProxyAddr() string
	CACertPath() string
	SetUpstreamProxy(raw string) error
	Start() error
	Close() error
	UpstreamProxy() string
}

// taskProxyInst 是一个任务级 MITM 实例及其受管端口/当前上游。
type taskProxyInst struct {
	tr       taskProxyConn
	port     int
	upstream string // 当前上游原文（""=直连 / globalProxy / socks5://...），变化检测用
}

// taskProxyManager 按 taskID 懒建并管理任务级 MITM 实例。零值不可用，经
// newTaskProxyManager 构造；全部方法并发安全。
type taskProxyManager struct {
	dir         string // 实例根目录（data/traffic-tasks）
	caRoot      string // 共享 CA 根目录（data/traffic/_ca）
	store       tunnelLister
	globalProxy func() string // 无隧道时的回落上游（每轮读）
	portMin     int
	portMax     int
	open        func(dir, addr, caRoot string) (taskProxyConn, error)
	mu          sync.Mutex
	proxies     map[int64]*taskProxyInst
}

// 任务级 MITM 端口占用台账（进程内）。端口池分配时作为已占集合的种子，避免
// 两个 manager/实例拿到同一端口。
var taskProxyPorts sync.Map // int -> struct{}

func registerTaskProxyPort(port int)   { taskProxyPorts.Store(port, struct{}{}) }
func unregisterTaskProxyPort(port int) { taskProxyPorts.Delete(port) }

func taskProxyPortInUse(port int) bool {
	_, ok := taskProxyPorts.Load(port)
	return ok
}

func newTaskProxyManager(dir string, store tunnelLister, globalProxy func() string, portMin, portMax int) *taskProxyManager {
	if portMin <= 0 || portMax < portMin {
		portMin, portMax = 21100, 21199
	}
	return &taskProxyManager{
		dir:         filepath.Join(dir, "traffic-tasks"),
		caRoot:      filepath.Join(dir, "traffic", "_ca"),
		store:       store,
		globalProxy: globalProxy,
		portMin:     portMin,
		portMax:     portMax,
		open: func(d, addr, caRoot string) (taskProxyConn, error) {
			return traffic.OpenWithCARoot(d, addr, caRoot)
		},
		proxies: map[int64]*taskProxyInst{},
	}
}

// parseTaskProxyPortRange 解析 settings task_proxy_port_range；空/非法回落默认
// 21100-21199（非法只记日志，不阻塞启动）。纯函数便于测试。
func parseTaskProxyPortRange(raw string) (int, int) {
	defMin, defMax, _ := tunnel.ParsePortRange(DefaultTaskProxyPortRange)
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return defMin, defMax
	}
	min, max, err := tunnel.ParsePortRange(raw)
	if err != nil {
		log.Printf("[taskproxy] settings task_proxy_port_range=%q 非法，回落 %s: %v",
			raw, DefaultTaskProxyPortRange, err)
		return defMin, defMax
	}
	return min, max
}

// pickUpstream 选任务上游：最新（id 最大）的 alive socks 隧道入口；无可用隧道
// 回落全局出口代理（可为 ""=直连）。portfwd 不是上游形态，跳过。
// suo5 入口带 --auth 鉴权，上游 URL 必须内嵌 user:pass（台账 deploy_params 里）。
// 纯函数。
func pickUpstream(recs []*db.TunnelRecord, globalProxy string) string {
	bestID := int64(-1)
	socksPort := 0
	var user, pass string
	for _, r := range recs {
		if r.State != db.TunnelAlive || r.Kind != tunnel.KindSocks || r.ID <= bestID {
			continue
		}
		var p tunnel.Plan
		if json.Unmarshal(r.DeployParams, &p) != nil || p.SocksPort <= 0 {
			continue
		}
		bestID, socksPort = r.ID, p.SocksPort
		user, pass = "", ""
		if r.Adapter == tunnel.AdapterSuo5 {
			user, pass = p.AuthUser, p.AuthPass
		}
	}
	if socksPort > 0 {
		addr := net.JoinHostPort("127.0.0.1", strconv.Itoa(socksPort))
		if user != "" {
			return "socks5://" + user + ":" + pass + "@" + addr
		}
		return "socks5://" + addr
	}
	return globalProxy
}

// resolveUpstream 读台账重算任务上游（容错：台账读失败返回 err，调用方保持现状）。
func (m *taskProxyManager) resolveUpstream(ctx context.Context, taskID int64) (string, error) {
	recs, err := m.store.ListByTask(ctx, taskID)
	if err != nil {
		return "", err
	}
	gp := ""
	if m.globalProxy != nil {
		gp = m.globalProxy()
	}
	return pickUpstream(recs, gp), nil
}

// ForTask 返回任务 worker 应使用的代理地址与 CA：首次调用懒建该任务的 MITM
// 实例，之后每次调用顺手重算上游（事件间隙的兜底，与 Refresh 互补）。
// 建实例失败只记日志并返回 "",""，调用方回落全局代理，绝不让录制子系统拖垮
// worker。
func (m *taskProxyManager) ForTask(ctx context.Context, taskID int64) (addr, caCert string) {
	if m == nil || taskID <= 0 {
		return "", ""
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	inst := m.proxies[taskID]
	if inst == nil {
		created, err := m.buildLocked(ctx, taskID)
		if err != nil {
			log.Printf("[taskproxy] 任务 %d MITM 实例创建失败（回落全局代理）: %v", taskID, err)
			return "", ""
		}
		inst = created
		m.proxies[taskID] = inst
		log.Printf("[taskproxy] 任务 %d MITM 实例就绪 %s（CA %s）", taskID, inst.tr.ProxyAddr(), inst.tr.CACertPath())
	}
	m.refreshLocked(ctx, taskID, inst)
	return inst.tr.ProxyAddr(), inst.tr.CACertPath()
}

// buildLocked 建实例：分配端口 → OpenWithCARoot（共享 CA）→ 初始上游 → 起监听
// → 端口登记。调用方必须持 m.mu。
func (m *taskProxyManager) buildLocked(ctx context.Context, taskID int64) (*taskProxyInst, error) {
	used := map[int]bool{}
	for _, inst := range m.proxies {
		used[inst.port] = true
	}
	taskProxyPorts.Range(func(k, _ any) bool {
		if p, ok := k.(int); ok {
			used[p] = true
		}
		return true
	})
	port, err := tunnel.AllocatePort(m.portMin, m.portMax, used, tunnel.CanListen)
	if err != nil {
		return nil, err
	}
	dir := filepath.Join(m.dir, strconv.FormatInt(taskID, 10))
	tr, err := m.open(dir, net.JoinHostPort("127.0.0.1", strconv.Itoa(port)), m.caRoot)
	if err != nil {
		return nil, err
	}
	inst := &taskProxyInst{tr: tr, port: port}
	if up, upErr := m.resolveUpstream(ctx, taskID); upErr != nil {
		log.Printf("[taskproxy] 任务 %d 台账读取失败，初始上游按回落处理: %v", taskID, upErr)
		inst.upstream = m.fallbackProxy()
	} else {
		inst.upstream = up
	}
	if err := tr.SetUpstreamProxy(inst.upstream); err != nil {
		_ = tr.Close()
		return nil, err
	}
	go func() {
		if err := tr.Start(); err != nil {
			log.Printf("[taskproxy] 任务 %d MITM 监听结束: %v", taskID, err)
		}
	}()
	registerTaskProxyPort(port)
	return inst, nil
}

func (m *taskProxyManager) fallbackProxy() string {
	if m.globalProxy != nil {
		return m.globalProxy()
	}
	return ""
}

// refreshLocked 重算并热切换单实例上游（变化才 SetUpstreamProxy）。调用方持 m.mu。
func (m *taskProxyManager) refreshLocked(ctx context.Context, taskID int64, inst *taskProxyInst) {
	up, err := m.resolveUpstream(ctx, taskID)
	if err != nil {
		log.Printf("[taskproxy] 任务 %d 台账读取失败，上游保持 %q: %v", taskID, inst.upstream, err)
		return
	}
	if up == inst.upstream {
		return
	}
	if err := inst.tr.SetUpstreamProxy(up); err != nil {
		log.Printf("[taskproxy] 任务 %d 上游 %q 无效，保持 %q: %v", taskID, up, inst.upstream, err)
		return
	}
	log.Printf("[taskproxy] 任务 %d 上游热切换: %q → %q", taskID, inst.upstream, up)
	inst.upstream = up
}

// Refresh 在隧道状态变化（新增/死亡/重拉/teardown）时热切换该任务实例上游。
// 实例不存在时不建（懒建语义：只有 worker 真跑才消耗端口与实例）。
func (m *taskProxyManager) Refresh(ctx context.Context, taskID int64) {
	if m == nil {
		return
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	if inst := m.proxies[taskID]; inst != nil {
		m.refreshLocked(ctx, taskID, inst)
	}
}

// RefreshAll 重算全部实例上游（全局出口代理变更时，无隧道任务的回落上游随之变）。
func (m *taskProxyManager) RefreshAll(ctx context.Context) {
	if m == nil {
		return
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	for id, inst := range m.proxies {
		m.refreshLocked(ctx, id, inst)
	}
}

// CloseTask 销毁任务实例：停监听、关索引、端口注销；CA/录制目录保留（留痕数据
// 不随实例销毁）。幂等。
func (m *taskProxyManager) CloseTask(taskID int64) {
	if m == nil {
		return
	}
	m.mu.Lock()
	inst := m.proxies[taskID]
	delete(m.proxies, taskID)
	m.mu.Unlock()
	if inst == nil {
		return
	}
	unregisterTaskProxyPort(inst.port)
	if err := inst.tr.Close(); err != nil {
		log.Printf("[taskproxy] 任务 %d MITM 实例关闭: %v", taskID, err)
	}
}

// Close 进程退出时全清（幂等）。
func (m *taskProxyManager) Close() {
	if m == nil {
		return
	}
	m.mu.Lock()
	insts := m.proxies
	m.proxies = map[int64]*taskProxyInst{}
	m.mu.Unlock()
	for id, inst := range insts {
		unregisterTaskProxyPort(inst.port)
		if err := inst.tr.Close(); err != nil {
			log.Printf("[taskproxy] 任务 %d MITM 实例关闭: %v", id, err)
		}
	}
}

// ── Manager 接线 ──────────────────────────────────────────────────────────

// TaskProxyForTask 返回任务级 MITM 地址与 CA。仅当流量录制开启时启用；捕获
// 关闭、实例创建失败或未接线时返回 "","" —— worker 回落现有全局出口。
func (m *Manager) TaskProxyForTask(ctx context.Context, taskID int64) (addr, caCert string) {
	if m == nil || m.taskProxy == nil || taskID <= 0 || !m.TrafficEnabled() {
		return "", ""
	}
	return m.taskProxy.ForTask(ctx, taskID)
}

// RefreshTaskProxy 在隧道状态变化时热切换该任务实例上游（无实例则 no-op）。
func (m *Manager) RefreshTaskProxy(ctx context.Context, taskID int64) {
	if m == nil || m.taskProxy == nil || taskID <= 0 {
		return
	}
	m.taskProxy.Refresh(ctx, taskID)
}

// RefreshAllTaskProxies 在全局出口变化时重算所有任务实例的回落上游。
func (m *Manager) RefreshAllTaskProxies(ctx context.Context) {
	if m == nil || m.taskProxy == nil {
		return
	}
	m.taskProxy.RefreshAll(ctx)
}

// CloseTaskProxy 任务删除/归档时销毁对应实例（幂等）。
func (m *Manager) CloseTaskProxy(taskID int64) {
	if m == nil || m.taskProxy == nil || taskID <= 0 {
		return
	}
	m.taskProxy.CloseTask(taskID)
}

// CloseAllTaskProxies 进程退出时全清。
func (m *Manager) CloseAllTaskProxies() {
	if m == nil || m.taskProxy == nil {
		return
	}
	m.taskProxy.Close()
}
