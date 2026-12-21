package server

import (
	"archive/zip"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/3169417664/kaiyang/agent"
	c2native "github.com/3169417664/kaiyang/c2/native"
	"github.com/3169417664/kaiyang/db"
	"github.com/3169417664/kaiyang/egress"
	"github.com/3169417664/kaiyang/hostd"
	"github.com/3169417664/kaiyang/intercept"
	"github.com/3169417664/kaiyang/kb"
	"github.com/3169417664/kaiyang/listener"
	"github.com/3169417664/kaiyang/llmpool"
	"github.com/3169417664/kaiyang/llmrec"
	"github.com/3169417664/kaiyang/report"
	"github.com/3169417664/kaiyang/sysres"
	"github.com/3169417664/kaiyang/telemetry"
	"github.com/3169417664/kaiyang/tlsmgr"
	"github.com/3169417664/kaiyang/traffic"
	"github.com/3169417664/kaiyang/vault"
	"github.com/Autumn-27/norma/llm"
	actool "github.com/Autumn-27/norma/tool"
	"github.com/Autumn-27/norma/transcript"
	"github.com/3169417664/kaiyang/config"
	"github.com/3169417664/kaiyang/i18n"
	"github.com/3169417664/kaiyang/llmpresets"
	"github.com/3169417664/kaiyang/opsec"
)

// BuildVersion is the backend application version, injected from cmd/pojun at
// startup (which in turn gets it from -ldflags "-X main.version=<tag>").
// Defaults to "dev" for local builds. Exposed to the frontend via GET /api/health.
var BuildVersion = "dev"

// Server exposes the POJUN backend over a JSON HTTP API for the shadcn/ui
// frontend.
type Server struct {
	m      *Manager
	engine *Engine
	ctx    context.Context

	skillDir string       // root directory for skill subdirectories
	keyDir   string       // directory holding jwt.key (next to the executable)
	dataDir  string       // browsable workspace root
	jwtKey   atomic.Value // HS256 signing key ([]byte); replaceable to revoke sessions

	// adminCfg 是管理面加固配置的运行期快照（issue #34）：Host 白名单/路径前缀
	// 每请求读取，保存后 reload 即生效，不重建路由。零值 = 全部关闭。
	adminCfg atomic.Value // adminPolicy

	// TOTP 第二因子（issue #34）：状态文件在 dataDir/mfa，挑战票据在进程内。
	totp          *totpStore
	mfaChallenges *mfaChallengeStore

	// 目标连续不可达熔断的退避自动重试（v0.12.19 下放 v0.4.137）。
	egressMu     sync.Mutex
	egressResume map[string]*egressResumeState

	// baseGOMAXPROCS 是进程启动时 Go 运行时的 P 数（Go 1.25+ 默认按 cgroup
	// 配额计算）。关闭资源自适应时恢复到它，而不是硬写 runtime.NumCPU。
	baseGOMAXPROCS int
	// baseMemLimit 是进程启动时的 Go 堆上限（含 GOMEMLIMIT 环境变量）。关闭
	// 资源自适应时恢复它，不能一律写成 MaxInt64——那会悄悄吃掉用户的 GOMEMLIMIT。
	baseMemLimit int64

	// 内置 HTTPS（默认为 off）：证书管理器、设置持久化与运行态。
	tlsMgr         *tlsmgr.Manager
	tlsActive      atomic.Bool
	tlsRuntimeAddr atomic.Value // string：当前进程实际监听的地址
	tlsAddrSaved   atomic.Bool  // 设置表里是否有 tls_https_addr（有则优先于 -addr）
	tlsMu          sync.Mutex
	tlsCancel      context.CancelFunc

	// loginLimiter 是 IP + 账号双维度登录失败限流器（进程内，单实例）。
	loginLimiter *loginLimiter

	// 文档预览（v0.4.21）：Office/PDF 取样转图片，单 worker 串行（LibreOffice
	// 的 UserInstallation 不能并发），queue 只放 artifact id。
	previewOnce sync.Once
	previewQ    chan int64
	previewMu   sync.Mutex
	previewIDs  map[int64]bool

	// lm is the process-wide callback listener. It is initialized lazily so an
	// installation that never needs a callback opens no extra socket or goroutine.
	listenOnce sync.Once
	// listeners 是红队回连接收器管理器（listener 包）：接住反弹 shell/OOB 回连
	// 并留证。绑定端口无需特权（1024+），不经 hostd。
	listeners *listener.Manager
	// vault 是凭据保险库（加密存储 SSH 跳板密码/私钥等）。
	vault *vault.Store
	// sessions 是内网会话运行时（移植自 ARTEX 0.4.8）。PG + vault 都可用时初始化；
	// nil = 未启用，所有 /api/sessions 与 session_* 工具返回「未启用」。
	sessions *sessionRuntime
	// tunnels 是多层代理隧道运行时（移植自 ARTEX 0.4.8）。依赖 PG + 会话子系统；
	// nil = 未启用，/api/tunnels 与 tunnel_* 工具返回「未启用」。
	tunnels *tunnelRuntime
	// reverse 是 penelope 反弹 shell handler（移植自 ARTEX 0.4.8 期 5）。依赖 PG +
	// 会话子系统；nil = 未启用，/api/reverse 与 reverse_listen 返回「未启用」。
	reverse *PenelopeHandler
	// c2native 是原生 C2 管理器（HTTP Beacon + 脚本植入体）。只有 PG 与
	// vault 都可用时才初始化；nil = 未启用（不起端口、不起 goroutine，
	// 所有 C2 API/工具返回「未启用」）。
	c2native *c2native.Manager
	// egress 是 SSH 跳板管理器：本地 SOCKS5 → 跳板机出网。
	egress *egress.Manager

	// concMu serializes concurrency-cap decisions (admission + reconcile) so a
	// scheduler tick and an HTTP settings change / task creation can't both count
	// free slots off the same snapshot and over-promote past the limit.
	concMu sync.Mutex

	// trafficRetentionMu serializes manual and scheduled traffic retention so two
	// passes cannot compute overlapping delete sets from stale counts.
	trafficRetentionMu sync.Mutex

	cfgMu     sync.Mutex
	chatAgent *agent.ChatAgent // conversational runner for the chat page; nil w/o LLM
	// llmProv is the fully-decorated global provider (recorder + failover chain)
	// installed by applyLLM. Task routers use it after an explicit chain is cleared.
	llmProv   llm.Provider
	llmDirect llm.Provider // concrete global provider, before any failover pool
	llmCfg    agent.Config // current LLM config (key not exposed)
	llmOn     bool
	llmProf   string // active LLM profile name (for llmrec tagging)

	// chatBusy guards the per-task main-agent run: the chat handler launches the
	// agent on the server's background ctx (not the request ctx) and returns
	// immediately, so a page reload / proxy timeout can't abort a live run. This
	// map serializes turns per task — one main-agent run at a time per task, so
	// concurrent messages don't corrupt the shared exp<id>-main transcript.
	chatMu   sync.Mutex
	chatBusy map[string]bool
	// chatCancel holds the cancel func for each in-flight conversation run (keyed by
	// convBusyKey), so a manual stop can abort JUST that session's agent run. Set/
	// cleared alongside chatBusy under chatMu. Aborting a run does NOT touch the P3
	// trigger queue — the drain goroutine simply proceeds to the next queued fire.
	chatCancel map[string]context.CancelCauseFunc

	// triggerQ buffers P3 trigger fires PER AGENT. A per-agent "pump" launches runs up
	// to a concurrency limit derived from the agent's策略: serial → limit 1 (+ optional
	// merge); parallel → limit = trigger_max_parallel (0=∞), no merge. triggerActive
	// counts in-flight runs per agent (replaces a boolean drain flag); a run's
	// completion decrements it and re-pumps to fill the freed slot. triggerCfg caches
	// the agent's last-read策略 so the pump never queries the DB while holding queueMu.
	// Distinct agents always run concurrently. Queue is in-memory (matches chatBusy); a
	// restart drops pending fires — the scheduler re-fires from watermarks next tick.
	queueMu       sync.Mutex
	triggerQ      map[string][]triggeredRun
	triggerActive map[string]int
	triggerCfg    map[string]triggerBehavior

	// profChatAgents caches a per-(agent, profile) ChatAgent (chat page). The agent
	// key participates because the same profile can run at different reasoning
	// efforts per agent; the profile-only key would leak one agent's effort into
	// another's chat. Built lazily on first use; invalidated when any profile is
	// saved/activated/deleted or an effort override changes.
	profMu         sync.Mutex
	profChatAgents map[chatAgentKey]*agent.ChatAgent

	// provByProfile caches ONE provider per (LLM profile id, effective reasoning
	// effort) so every agent bound or pinned to the same profile at the same
	// effort shares a single provider instance — hence one rate limiter. applyLLM
	// also resolves the persisted global-active profile through this cache, so
	// global fallback and task chains do not accidentally double the configured
	// request rate. Cleared on profile edits, then repopulated by active reapply.
	provCacheMu   sync.Mutex
	provByProfile map[provKey]*provEntry
	provCacheGen  uint64

	// llmHealth is the process-wide circuit-breaker state for LLM failover (轮询).
	// It deliberately lives OUTSIDE the provider caches: rebuilding the chain
	// (saving an unrelated profile, flipping a setting) must not erase what we
	// learned about which backends are out of credit / rate-limited.
	llmHealth *llmpool.Registry

	// Explicit task chains use one task-scoped dynamic provider shared by goals,
	// planner, workers, and the main agent. Bundles are stable; their runtime reads
	// the persisted current profile at every new LLM call.
	taskAgentMu sync.Mutex
	taskAgents  map[string]*taskAgentBundle

	// Cold task archives run through one persistent FIFO worker. The buffered wake
	// channel coalesces enqueue bursts; the database remains the source of truth.
	archiveWake chan struct{}
	archiveWG   sync.WaitGroup
	side        *sideQuestionState
}

// provKey identifies a cached provider: the profile plus the reasoning effort it
// was built with. Agents sharing both share one provider (and rate limiter) while
// an agent effort override never mutates another agent's provider.
type provKey struct {
	profileID int64
	effort    string
}

// chatAgentKey identifies a cached ChatAgent. The agent key participates because
// reasoning effort is resolved per (agent, profile).
type chatAgentKey struct {
	agentKey  string
	profileID int64
}

// provEntry is a cached provider + its config for one LLM profile id.
type provEntry struct {
	prov llm.Provider
	cfg  agent.Config
}

// triggeredRun is one queued P3 trigger fire awaiting its turn for an agent.
// taskID + mergeable let the drainer coalesce several event triggers (finding/goal)
// from the SAME task into one conversation before it starts (interval fires don't merge).
type triggeredRun struct {
	agentKey  string
	title     string
	message   string // 事件正文(触发语 + 工具/入参/返回等);不含任务描述/目标头
	taskID    int64  // source task for finding/goal triggers; 0 for interval/none
	taskDesc  string // 任务描述(任务级,同任务相同);合并时只渲染一次
	taskGoal  string // 任务目标(任务级,同任务相同);合并时只渲染一次
	mergeable bool   // true for finding/goal event triggers (merge by taskID)
}

func New(ctx context.Context, m *Manager, skillDir string, dataDir string, keyDir string) *Server {
	key, err := loadOrCreateJWTKey(keyDir, dataDir)
	if err != nil {
		log.Fatalf("[auth] JWT key: %v", err)
	}
	s := &Server{m: m, engine: NewEngine(m), ctx: ctx, skillDir: skillDir, keyDir: keyDir, dataDir: dataDir, loginLimiter: newLoginLimiter(), chatBusy: map[string]bool{},
		chatCancel: map[string]context.CancelCauseFunc{}, triggerQ: map[string][]triggeredRun{},
		triggerActive: map[string]int{}, triggerCfg: map[string]triggerBehavior{},
		profChatAgents: map[chatAgentKey]*agent.ChatAgent{},
		provByProfile:  map[provKey]*provEntry{}, llmHealth: newLLMHealthRegistry(m.pg),
		taskAgents: map[string]*taskAgentBundle{}, archiveWake: make(chan struct{}, 1)}
	s.jwtKey.Store(key)
	s.refreshEgressFingerprints()
	s.totp = newTOTPStore(dataDir)
	s.mfaChallenges = newMFAChallengeStore()
	s.reloadAdminGuard()
	// 界面语言（v0.4.138）：启动时从 settings 表加载 ui_locale 到缓存；
	// 若表无值且 config.json 带 ui.locale（首装 --lang），则播种一次。
	if s.m != nil && s.m.pg != nil {
		if v, ok, _ := s.m.pg.GetSetting("ui_locale"); ok && v != "" {
			s.setUILocale(v)
		} else {
			s.seedUILocaleFromConfig(config.Load().UI.Locale)
		}
	}
	// 资源自适应在设置页开启时可能修改 GOMAXPROCS/GOMEMLIMIT；先记下进程
	// 启动值（Go 1.25+ 默认按 cgroup 配额算），关闭时才能原样恢复。
	s.captureBaseRuntime()
	// 证书管理器必须早于路由注册：设置页与监听都依赖它。失败只记录，不阻塞启动。
	s.initTLS()
	llmpresets.InitCache(dataDir) // 厂商模型元数据缓存（7 天 TTL，失败静默用内嵌快照）
	// OPSEC 身份环境目录（.curlrc/_curlrc，CURL_HOME 兜底）。
	if err := opsec.EnsureIdentityHome(filepath.Join(dataDir, "identity")); err != nil {
		log.Printf("[opsec] 身份环境目录初始化失败: %v", err)
	}
	authSessionTestSink = s.m.pg
	s.m.pg.EnsureKnowledgeVectorSchema()
	if err := upgradeLegacyAssetAuthCredentials(s.m.pg); err != nil {
		log.Printf("[credentials] 存量 auth 迁移失败: %v", err)
	}
	agent.KnowledgeStore = s.kb()
	agent.FindingLookup = m.pg.GetFinding
	s.engine.SetCustomExecutor(s.runCustomExecutorFor)
	s.bootstrapRBAC()
	s.seedFusion()
	// 模板库默认正文作为提示词四级链的第③级（任务快照 > 全局覆盖 > 模板默认 > 内置）。
	if m.pg != nil {
		agent.PlannerTemplateDefault = func() string { return m.pg.DefaultPromptTemplateBody("planner") }
		agent.WorkerTemplateDefault = func() string { return m.pg.DefaultPromptTemplateBody("worker") }
	}
	s.listeners = listener.NewManager()
	agent.SetListenerManager(s.listeners)
	// 带外回调检测（OAST）：manager 启动时按 config 开启（只绑 loopback），
	// 这里把实例注入 agent 工具层；nil（未启用/启动失败）时 oast_token/
	// oast_poll 调用返回未启用错误。
	agent.SetOAST(m.OAST())
	s.initOperatorDirective()
	s.initKBBundle()
	s.egress = egress.NewManager()
	if m.pg != nil {
		if vs, verr := vault.Open(keyDir, dataDir, m.pg); verr != nil {
			log.Printf("[vault] 初始化失败（凭据保险库不可用）: %v", verr)
		} else {
			s.vault = vs
		}
		// Payload Lab 只依赖 PG（产物落 data/payloads，不碰 vault、不开端口）。
		agent.SetPayloadLabStore(s)
		// 原生 C2：监听器/会话/任务依赖 PG，bootstrap secret 加密存储依赖 vault。
		// 任一不可用则保持 nil——不开端口、不起 goroutine，所有 C2 API/工具
		// 返回「未启用」。ResumeRunning 只恢复显式配置过的监听器。
		if s.vault != nil {
			s.c2native = c2native.New(m.pg, s.c2SecretResolver)
			agent.SetNativeC2Store(s)
			go s.c2native.ResumeRunning(s.ctx)
		}
	}
	// 内网会话子系统：建表 + 恢复 status=alive 的会话（依赖 PG 与 vault）。
	s.initSessions()
	s.registerReconTool()
	s.registerVPS()
	// 系统资源采样（仪表盘卡片）：5 秒一次，进程级单例。
	sysres.Start(s.m.dir)
	// 内置武器库（离线 A 轨，移植自 ARTEX 优化版 L10）：启动时建索引（约 150ms），
	// 之后 kb_* 工具与提示词里的库规模都读内存。失败不阻断启动。
	kb.Load()
	log.Printf("[kb] %s", kb.Summary())
	s.initTunnels()
	// 反弹 shell handler：把上期 kind=reverse 的 alive 会话如实标 dead（进程内存
	// 态不可恢复），并注入 reverse_listen 的进程级实现。
	s.initReverse(m.dir)
	agent.SetConnectBackResolver(func(port int) agent.ConnectBack {
		cb := s.ResolveConnectBack(port)
		return agent.ConnectBack{Mode: cb.Mode, LHOST: cb.LHOST, LPORT: cb.LPORT, Via: cb.Via}
	})
	s.initSideQuestions()
	// 熔断阈值/冷却是失败路径上的热参数，启动时把全局重试策略推给 Registry 一次；
	// 之后每次保存策略再推一次（saveLLMRetryPolicy）。
	s.applyRetryPolicy()
	// Every task uses a stable task router. An empty explicit chain is resolved by
	// that router through Agent bindings and then the global provider, so adding a
	// first chain to a running task takes effect on its very next LLM call.
	s.engine.SetAuthoritativeAgentResolver(func(t *Task) (*agent.Planner, *agent.Worker) {
		if !s.taskRuntimeAvailable(t, "planner", "worker") {
			return nil, nil
		}
		b := s.agentsForTask(t)
		return b.pl, b.wk
	})
	// Global readiness (Ready()/llm_configured): a global active LLM provider is
	// installed. Task-level runnability is separate (ReadyFor → the resolver above).
	s.engine.SetReadiness(func() bool {
		s.cfgMu.Lock()
		defer s.cfgMu.Unlock()
		return s.llmOn
	})

	// 目标连续不可达（v0.4.137 下放 v0.12.18/19）：engine 判定命中后由 server 落地
	// 自动暂停（DB 持久化 + 取消在跑会话 + 补偿），并安排退避自动恢复。
	s.engine.SetAutoPause(func(t *Task, cause error) {
		if _, err := s.applyTaskControlWithCause(t, "pause", cause); err != nil {
			log.Printf("[egress] task %s 自动暂停失败: %v", t.ID, err)
			return
		}
		// 退避自动重试：暂停不是终点，按 5/15/30/60/120 分钟恢复再试；
		// 仍不可达会再次暂停并进入下一档退避。
		delay, level := s.scheduleEgressResume(t.ID)
		s.engine.EmitSystemActivity(t, fmt.Sprintf(
			"目标连续不可达：已暂停，将在 %s 后自动恢复重试（第 %d 次退避；仍失败则继续按 5/15/30/60/120 分钟递增）。",
			delay.Round(time.Second), level))
	}) // Wire DB-stored prompt templates into the agents (新版方案 §3.3 / §5a). With no
	// override row, agents keep their built-in defaults — behavior is unchanged.
	if m.pg != nil {
		agent.PromptOverride = func(key string) (string, bool) {
			a, err := m.pg.GetAgentByKey(key)
			if err != nil || a == nil {
				return "", false
			}
			t, err := m.pg.CurrentPrompt(a.ID)
			if err != nil || t == "" {
				return "", false
			}
			return t, true
		}
		// Wire DB-stored wrap-up (settlement) prompts. Empty column → built-in default.
		agent.WrapupOverride = func(key string) (string, bool) {
			a, err := m.pg.GetAgentByKey(key)
			if err != nil || a == nil || a.WrapupPrompt == "" {
				return "", false
			}
			return a.WrapupPrompt, true
		}
		// Wire DB-stored wrap-up turn budgets. 0 / missing → built-in per-agent default.
		agent.WrapupMaxTurnsOverride = func(key string) (int, bool) {
			a, err := m.pg.GetAgentByKey(key)
			if err != nil || a == nil || a.WrapupMaxTurns <= 0 {
				return 0, false
			}
			return a.WrapupMaxTurns, true
		}
		// Wire DB-stored TASK-TIMEOUT wrap-up prompt/turns (worker/planner). Empty/0 → default.
		agent.WrapupTaskTimeoutOverride = func(key string) (string, bool) {
			a, err := m.pg.GetAgentByKey(key)
			if err != nil || a == nil || a.TaskTimeoutWrapupPrompt == "" {
				return "", false
			}
			return a.TaskTimeoutWrapupPrompt, true
		}
		agent.WrapupTaskTimeoutTurnsOverride = func(key string) (int, bool) {
			a, err := m.pg.GetAgentByKey(key)
			if err != nil || a == nil || a.TaskTimeoutWrapupMaxTurns <= 0 {
				return 0, false
			}
			return a.TaskTimeoutWrapupMaxTurns, true
		}
		// scope_auto_approve 策略注入（默认 all；POJUN_SCOPE_AUTO_APPROVE/设置页可覆盖）。
		m.pg.SetScopeAutoApprove(func() string { return scopeAutoApproveFromPG(m.pg) })
		wireAgentAugment(m.pg, s.skillDir, s.hostTools)        // 可见 skills/MCP + 流量/编排 host 工具装配进 agent 工具集
		agent.SetCweSkillIndex(BuildCweSkillIndex(s.skillDir)) // CWE→方法论 skill 联动（漏洞情报工具输出 related_skills）
		// 只放二进制、漏带 skills/ 是常见部署错误（内部版 v0.12.50 同款）：技能库会
		// 静默为空，Agent 看不到内置方法论。明确提示一次便于运维发现（不阻断启动）。
		if ents, rerr := os.ReadDir(s.skillDir); rerr == nil && len(ents) == 0 {
			log.Printf("[skills] 技能目录为空（%s）：发布包需要带 skills/，或用 KAIYANG_SKILL_DIR 指定；否则内置技能不可见", s.skillDir)
		}
		domainReg := buildDomainReg(m.Assets(), s.hostEnvCallbacks())
		wireTools(m.pg, domainReg) // 内置工具表：按 agent 过滤 + 覆盖描述/schema + 注入默认值
		seedPrompts(m.pg)          // 内置 agent 默认提示词正文播种进 agent_prompts(仅空时)
		s.seedOrchestrationTools() // P2 跨任务编排工具 seed 进 tools 表(可按 agent 绑定)
		s.seedFusionAgents()       // 预置 trace_cleaner / vuln_dispatcher（工具已 seed）
		if err := s.seedFindingRetester(); err != nil {
			log.Printf("[retester] seed: %v", err)
		}
		go s.evidenceStore().RunGC(s.ctx)
		go s.recoverPendingPreviews()     // 文档预览：恢复上次未完成的队列（v0.4.23）
		go s.recoverEmptyFindingReports() // 空报告巡检：重启/崩溃后补写被中断的报告（v0.4.63）
		go s.findingInvocationRetryLoop() // Finding 派发补发（每 10 分钟）
		go s.pruneNotificationHistory() // 通知历史保留 90 天（v0.4.137）
		s.seedPythonInterpreter()         // 自定义脚本工具:开机检测 python 解释器入库(仅空时)
		go newScheduler(s).Run(s.ctx)     // P3 触发器调度(定时/finding/目标事件),仅自定义 agent
		// 漏洞 IM 推送投递引擎。与 Scheduler 并列但独立：推送的实时性要求(3s)
		// 与触发器的业务节奏不同，且两者失败互不牵连——推送卡住不该影响 agent 触发。
		go newNotifier(s).Run(s.ctx)
		s.startCleanupWorker(s.ctx)
		s.startTrafficRetentionWorker()
		// Verify every enabled MCP at startup (connect + tools/list) and record
		// health. Async so it never blocks startup.
		go s.checkMCPHealthOnStartup()
		logSink.SetDB(ctx, m.pg) // restore last 100 log rows and enable async persistence
	}
	// precedence: persisted DB config > env.
	if cfg, ok := s.loadLLMConfig(); ok {
		if err := s.applyLLM(cfg); err != nil {
			log.Printf("[engine] saved LLM config init failed — engine idle: %v", err)
		} else {
			log.Printf("[engine] LLM configured from DB: %s / %s", cfg.Provider(), cfg.Model)
		}
	} else if cfg, ok := agent.FromEnv(); ok {
		if err := s.applyLLM(cfg); err != nil {
			log.Printf("[engine] env provider init failed — engine idle: %v", err)
		} else {
			log.Printf("[engine] LLM configured from env: %s / %s", cfg.Provider(), cfg.Model)
		}
	} else {
		log.Printf("[engine] no LLM provider configured — engine idle until set via /api/llm or env")
	}
	// 资源自适应：读到数据库后按设置生成计划（默认关闭 = 只探测、不改变任何
	// 运行时行为）。放在恢复任务运行时之前，保证恢复的任务看到的是最终 plan。
	s.applyResourcePlan()
	s.restoreTaskRuntimes()
	s.startPeakValleyScheduler(ctx)
	go s.reconcileConcurrency()
	s.startTaskArchiveWorker()
	// 让特权安装助手跟上主程序版本：它装在 root 拥有的 /usr/local/bin，
	// 主服务写不进去，只能由它自己换装——这里只负责发现版本不一致并通知。
	s.StartHostdReconcile()
	s.wireInterceptReviewer() // LLM 兜底审批:未命中拦截规则的命令交给模型判定
	// 每小时重算一次，跟上扩容/容器限额调整；只重算计划，不写系统配置。
	go s.resourceLoop(ctx)
	// OpenTelemetry（上游 v0.4.118 P2-3）：从设置读取；默认关闭 = 全局 no-op。
	s.applyTelemetry(ctx)
	// LLM 额度卡片：按各配置自己的 interval 定时查询（0=只手动，永不自动）。
	go s.llmQuotaLoop()
	return s
}

// Close releases process-scoped resources owned by Server. It is safe to call
// repeatedly; listener.Manager.Stop is idempotent.
func (s *Server) Close() {
	s.stopAllEgressResumes()
	if s == nil {
		return
	}
	// 原生 C2 监听器随进程优雅退出（StopAll 幂等；未启用时 nil）。
	if s.c2native != nil {
		s.c2native.StopAll()
	}
	// Flush buffered traces before the process exits; no-op when tracing is off.
	telemetry.Disable()
}

// Restored deadline and worker loops must inherit the same context as new tasks,
// including the side-question checkpoint publisher installed during startup.
func (s *Server) restoreTaskRuntimes() {
	m := s.m
	// reload tasks persisted on disk so the task list survives a restart, and
	// restore persisted paused state (so a task paused before restart stays paused).
	for _, t := range m.LoadExisting() {
		lifecycle := t.lifecycleSnapshot()
		// clear stale 'running' intents from a prior crash/restart (no live worker
		// owns them) so they re-claim instead of spinning forever in the UI.
		if n, _ := t.Store.ResetRunningIntents(); n > 0 {
			log.Printf("[engine] task %s 重置 %d 个残留 running 意图为 open", t.ID, n)
		}
		if lifecycle.Paused || lifecycle.PeakHold {
			s.engine.Pause(t.ID, agent.AbortPausedOnReload)
		}
		// 任务级超时:为每个未终态、带 timeout 的任务起 deadline 协调器,独立于 planner/worker
		// loop——非活跃任务重启后也能在到点后被收尾(deadline 已过则立即走收尾时序)。
		if !isTerminalStatus(lifecycle.Status) {
			s.engine.startDeadlineCoordinator(s.ctx, t)
		}
	}
	// #99：重启后自动恢复运行中任务（auto_resume_on_restart，默认 true）。
	s.autoResumeRunningTasks()
	// Restore every task that had already been admitted before shutdown. Starting
	// only the active UI task left other non-queued tasks counted as concurrency
	// occupants without live loops, which could permanently block the persistent
	// FIFO. Paused loops remain idle; queued tasks are admitted below as slots allow.
	//
	// auto_resume_on_restart=false 时不自动拉起「重启前处于 running」的任务：
	// 它们保持 running 但无循环，等用户先暂停再恢复（走 control 的 resuming
	// 准入路径）后继续，避免关掉开关后仍被这里重新点火。
	autoResume := s.autoResumeRestart()
	for _, t := range m.List() {
		lifecycle := t.lifecycleSnapshot()
		if lifecycle.Queued || isTerminalStatus(lifecycle.Status) {
			continue
		}
		if !autoResume && lifecycle.Status == "running" && !lifecycle.Paused && !lifecycle.PeakHold {
			continue
		}
		s.engine.Run(s.ctx, t)
	}
}

// agentMaxTurns returns the configured max_turns for an agent key (0 = unlimited,
// also the fallback when no DB or no row).
func (s *Server) agentMaxTurns(key string) int {
	if s == nil || s.m == nil || s.m.pg == nil {
		return 0
	}
	a, err := s.m.pg.GetAgentByKey(key)
	if err != nil || a == nil {
		return 0
	}
	return a.MaxTurns
}

// agentRunSeconds returns the configured wall-clock run budget (seconds) for an
// agent key (0 = unlimited; 1200 fallback when no DB or no row, matching the
// seed default and upstream POJUN-upstream).
//
// 兜底值跟着种子默认走（1200），不是 3600：DB 读不出来时回落到一个**长** run
// 会让所有意图一起变慢（2026-10-21 实测 3600s 时 4 个意图跑满一小时、
// 4.1 小时机时零产出）。宁可短。
func (s *Server) agentRunSeconds(key string) int {
	if s == nil || s.m == nil || s.m.pg == nil {
		return 1200
	}
	a, err := s.m.pg.GetAgentByKey(key)
	if err != nil || a == nil {
		return 1200
	}
	return a.RunSecs
}

// loadLLMConfig reads the active LLM profile from PG (llm_profiles).
func (s *Server) loadLLMConfig() (agent.Config, bool) {
	p, err := s.m.pg.ActiveProfile()
	if err != nil || p == nil {
		return agent.Config{}, false
	}
	cfg := agent.ConfigFrom(p.Format, p.Model, p.BaseURL, p.APIKey, p.Proxy)
	cfg.RatePerSecond, cfg.RatePerMinute = p.RatePerSecond, p.RatePerMinute
	cfg.ContextWindowK = p.ContextWindowK
	cfg.ThinkingType = p.ThinkingType
	cfg.ReasoningEffort = p.ReasoningEffort
	cfg.Stream = p.Streaming
	cfg.MaxTokens, cfg.MaxTokensField = p.MaxTokens, p.MaxTokensField
	cfg.SessionHeaderKey = p.SessionHeaderKey
	cfg.UserAgent = p.UserAgent
	cfg.StripHistoryThinking = p.StripHistoryThinking
	s.applyProfileRetry(&cfg, p)
	if cfg.APIKey == "" {
		return cfg, false
	}
	s.cfgMu.Lock()
	s.llmProf = p.Name
	s.cfgMu.Unlock()
	return cfg, true
}

// saveLLMConfig persists the LLM config as the active "default" profile in PG.
func (s *Server) saveLLMConfig(cfg agent.Config) error {
	// cfg.Provider() already returns one of the three valid format strings
	// (anthropic / openai / openai-responses), matching the DB CHECK constraint.
	format := cfg.Provider()
	var id int64
	// 这个 legacy 端点的请求体不含轮询/收发/输出上限参数,故把库里已存的值原样带回 —
	// 否则每次保存都会把 profile 的 priority、pool_exclude、streaming 以及输出上限
	// (max_tokens / max_tokens_field)悄悄重置成零值。
	var priority int
	var poolExclude bool
	streaming := true // 旧库/新建默认流式
	var maxTokens int
	var maxTokensField string
	var sessionHeaderKey string
	var userAgent string
	var stripHistoryThinking bool
	var retry db.RetryOverride
	if profs, _ := s.m.pg.ListProfiles(); profs != nil {
		for _, p := range profs {
			if p.Name == "default" {
				id, priority, poolExclude, streaming = p.ID, p.Priority, p.PoolExclude, p.Streaming
				maxTokens, maxTokensField = p.MaxTokens, p.MaxTokensField
				sessionHeaderKey = p.SessionHeaderKey
				userAgent = p.UserAgent
				stripHistoryThinking = p.StripHistoryThinking
				retry = p.Retry
				break
			}
		}
	}
	newID, err := s.m.pg.SaveProfile(&db.LLMProfile{
		ID: id, Name: "default", Format: format, Model: cfg.Model, BaseURL: cfg.BaseURL, Proxy: cfg.Proxy,
		APIKey: cfg.APIKey, RatePerSecond: cfg.RatePerSecond, RatePerMinute: cfg.RatePerMinute,
		ContextWindowK: cfg.ContextWindowK, ThinkingType: cfg.ThinkingType, ReasoningEffort: cfg.ReasoningEffort, IsDefault: true,
		Priority: priority, PoolExclude: poolExclude, Streaming: streaming,
		MaxTokens: maxTokens, MaxTokensField: maxTokensField, SessionHeaderKey: sessionHeaderKey,
		UserAgent: userAgent, StripHistoryThinking: stripHistoryThinking,
		Retry:     retry,
	})
	if err != nil {
		return err
	}
	return s.m.pg.SetActiveProfile(newID)
}

// reapplyActiveProfile hot-reloads the engine from the active DB profile so that
// saving or activating a profile takes effect without a restart. Best-effort:
// logs on failure and leaves the running engine untouched.
func (s *Server) reapplyActiveProfile() {
	cfg, ok := s.loadLLMConfig()
	if !ok {
		return
	}
	if err := s.applyLLM(cfg); err != nil {
		log.Printf("[engine] reapply active profile failed: %v", err)
		return
	}
	log.Printf("[engine] LLM reapplied from active profile: %s / %s", cfg.Provider(), cfg.Model)
}

// webSearchFor gates the global web-search opts (backend/key) by an agent's own
// web_search flag: the backend/key come from the global config, each agent decides on/off.
func (s *Server) webSearchFor(key string) agent.WebSearchOpts {
	o := s.m.WebSearchOpts()
	if a, err := s.m.pg.GetAgentByKey(key); err != nil || a == nil || !a.WebSearch {
		o.Enabled = false
	}
	return o
}

// nonStreamingResolver returns a resolver capturing a profile's streaming choice.
// The agents read it per run; a profile change rebuilds the agents (applyLLM),
// so the captured value is always the one in effect for this build.
func nonStreamingResolver(cfg agent.Config) func() bool {
	nonStreaming := !cfg.Stream
	return func() bool { return nonStreaming }
}

// maxTokensResolver mirrors nonStreamingResolver for the per-reply output cap.
func maxTokensResolver(cfg agent.Config) func() int {
	maxTokens := cfg.MaxTokens
	return func() int { return maxTokens }
}

// applyLLM (re)builds the planner/worker/main-agent from cfg and installs them on
// the running engine as the GLOBAL active pair. Safe to call at runtime (UI configures LLM).
func (s *Server) applyLLM(cfg agent.Config) error {
	s.refreshEgressFingerprints()
	var prov llm.Provider
	// A persisted active profile must use the same cached provider as task chains
	// and Agent bindings, otherwise each path owns a separate rate limiter.
	if active, _ := s.m.pg.ActiveProfile(); active != nil {
		if activeCfg, ok := s.loadProfileConfig(active.ID); ok && activeCfg == cfg {
			prov, _, _ = s.providerForProfile(active.ID)
		}
	}
	if prov == nil {
		var err error
		prov, err = cfg.NewProvider()
		if err != nil {
			return err
		}
		// Non-persisted/env configs do not have a profile cache key.
		s.cfgMu.Lock()
		profName := s.llmProf
		s.cfgMu.Unlock()
		prov = llmrec.Wrap(prov, s.m.PG(), cfg.Model, profName, cfg.ThinkingType, cfg.ReasoningEffort, s.m.LLMRecordEnabled)
		prov = bindSideProvider(prov, cfg, 0, profName)
	}
	s.cfgMu.Lock()
	s.llmDirect = prov
	s.cfgMu.Unlock()
	// LLM 轮询(默认关):把激活配置包进故障转移链,当前配置不可用时自动切下一个。
	// 只影响「走全局激活配置」的这条路径——agent 绑定 / 任务 pin 的走 providerForProfile,
	// 默认仍然独占该配置(见 poolForBinding)。关闭或无备选时返回原 provider,行为不变。
	if act, err := s.m.pg.ActiveProfile(); err == nil && act != nil {
		prov = s.poolForActive(act.ID, prov, cfg)
	}
	// No global planner/worker pair: every task runs on its own task-routed pair
	// (agentsForTask), resolved through the engine's authoritative resolver. Global
	// readiness (Ready()/llm_configured) is reported from s.llmOn, set below.

	tx := transcript.NewStore(filepath.Join(s.m.dir, "transcripts"))
	win := cfg.CompactionWindow()
	// chat stays the GLOBAL fallback since one ChatAgent serves many agent keys — its
	// per-agent binding is resolved at Chat time (runConversationSync →
	// chatAgentForProfile). The main-agent has no global instance: each task builds its
	// own via agentsForTask (task-routed), so nothing is constructed for it here.
	s.cfgMu.Lock()
	// chat agent serves MANY custom agents by key → it holds the GLOBAL opts
	// (backend/key) and gates Enabled per-conversation-agent at Chat time. 对话始终用激活配置。
	s.chatAgent = agent.NewChatAgent(prov, cfg.Model, s.m.dir, tx, win) // chat page runner
	s.chatAgent.SetProxy(s.m.ProxyAddr(), s.m.ProxyCACert())
	s.chatAgent.SetWebSearch(s.m.WebSearchOpts())
	s.chatAgent.SetGuard(s.chatGuard())
	s.chatAgent.SetNonStreaming(nonStreamingResolver(cfg))
	s.chatAgent.SetMaxTokens(maxTokensResolver(cfg))
	s.chatAgent.SetNoaEnabled(s.m.NoaCompactionEnabled) // 实验功能:noa 上下文压缩(每 run 读)
	s.llmProv = prov
	s.llmCfg = cfg
	s.llmOn = true
	s.cfgMu.Unlock()
	s.invalidateTaskAgents()

	// wake the active task so a task created while idle starts exploring.
	if t := s.m.ActiveTask(); t != nil {
		t.Notify()
	}
	return nil
}

// loadProfileConfig builds an agent.Config from a specific profile id (with its key).
// ok=false when the profile is missing or has no api key.
func (s *Server) loadProfileConfig(id int64) (agent.Config, bool) {
	p, err := s.m.pg.ProfileByID(id)
	if err != nil || p == nil {
		return agent.Config{}, false
	}
	cfg := agent.ConfigFrom(p.Format, p.Model, p.BaseURL, p.APIKey, p.Proxy)
	cfg.RatePerSecond, cfg.RatePerMinute = p.RatePerSecond, p.RatePerMinute
	cfg.ContextWindowK = p.ContextWindowK
	cfg.ThinkingType = p.ThinkingType
	cfg.ReasoningEffort = p.ReasoningEffort
	cfg.Stream = p.Streaming
	cfg.MaxTokens, cfg.MaxTokensField = p.MaxTokens, p.MaxTokensField
	cfg.SessionHeaderKey = p.SessionHeaderKey
	cfg.UserAgent = p.UserAgent
	cfg.StripHistoryThinking = p.StripHistoryThinking
	s.applyProfileRetry(&cfg, p)
	if cfg.APIKey == "" {
		return cfg, false
	}
	return cfg, true
}

// effectiveProfileForAgent resolves the LLM profile id an agent should run on, by
// precedence: agent binding (agents.llm_profile_id) → pin (task/conversation) → nil
// (caller falls back to the global active profile). A binding to a deleted profile
// can't happen (FK ON DELETE SET NULL); an otherwise-invalid one is dropped downstream
// by loadProfileConfig, letting the caller fall back.
func (s *Server) effectiveProfileForAgent(agentKey string, pinID *int64) *int64 {
	if s.m.pg != nil && agentKey != "" {
		if a, _ := s.m.pg.GetAgentByKey(agentKey); a != nil && a.LLMProfileID != nil {
			return a.LLMProfileID
		}
	}
	return pinID
}

// resolveChatAgent picks the ChatAgent for one conversation: the agent's own
// binding or this conversation's chosen profile first, the global active config
// only as a fallback. Both the send precheck and the background runner MUST use
// this — resolving differently in the two paths is how a conversation that had
// picked a valid profile still got rejected with "LLM 未配置" when no global
// config was active.
func (s *Server) resolveChatAgent(c *db.Conversation) *agent.ChatAgent {
	ca := s.chatAgentRef()
	if eff := s.effectiveProfileForAgent(c.AgentKey, c.LLMProfileID); eff != nil {
		if pa := s.chatAgentForProfile(c.AgentKey, *eff); pa != nil {
			ca = pa
		}
		return ca
	}
	// Global fallback: when this agent has an effort override on the globally
	// active profile, build a per-(agent, profile) chat agent; otherwise the shared
	// global one is correct.
	if act, err := s.m.pg.ActiveProfile(); err == nil && act != nil {
		if _, ok, err := s.m.pg.EffortOverride(c.AgentKey, act.ID); err == nil && ok {
			if pa := s.chatAgentForProfile(c.AgentKey, act.ID); pa != nil {
				ca = pa
			}
		}
	}
	return ca
}

// chatUnavailableReason explains why no ChatAgent could be resolved, so the user
// knows whether to add a config, activate one, or pick one for this conversation
// — rather than a flat "not configured" that hides which of those it is.
func (s *Server) chatUnavailableReason() string {
	if s.m.pg != nil {
		if profiles, err := s.m.pg.ListProfiles(); err == nil && len(profiles) == 0 {
			return "尚未配置 LLM：请到 系统 → LLM 配置 添加一个配置"
		}
		if active, err := s.m.pg.ActiveProfile(); err == nil && active == nil {
			return "没有已激活的 LLM 配置：请到 系统 → LLM 配置 激活一个，或在本对话为该会话指定一个配置"
		}
	}
	return "LLM 未就绪，无法对话：请检查 系统 → LLM 配置是否有可用且已激活的配置"
}

// providerForProfile returns a cached provider+cfg for a profile id using the
// profile's own reasoning effort. Used by paths with no agent identity (pin,
// interception, side questions, compactor) where a per-agent override must not
// apply. Agent-aware call sites use providerForAgentProfile.
func (s *Server) providerForProfile(id int64) (llm.Provider, agent.Config, bool) {
	if s == nil || s.m == nil || s.m.pg == nil {
		return nil, agent.Config{}, false
	}
	p, err := s.m.pg.ProfileByID(id)
	if err != nil || p == nil {
		return nil, agent.Config{}, false
	}
	return s.providerForProfileEffort(p, p.ReasoningEffort, "")
}

// providerForAgentProfile resolves the effort this agent should use on this
// profile (override → profile → unset) and returns the matching cached provider.
// The override is resolved per call so a failover to another profile re-resolves
// against the target profile instead of carrying the previous one's value.
func (s *Server) providerForAgentProfile(agentKey string, id int64) (llm.Provider, agent.Config, bool) {
	if s == nil || s.m == nil || s.m.pg == nil {
		return nil, agent.Config{}, false
	}
	p, err := s.m.pg.ProfileByID(id)
	if err != nil || p == nil {
		return nil, agent.Config{}, false
	}
	effort, _ := s.resolveEffort(agentKey, p)
	return s.providerForProfileEffort(p, effort, agentKey)
}

// providerForProfileEffort builds (or reuses) one provider for an exact
// (profile, effective effort) pair. Sharing is keyed on the pair, so agents with
// identical effective effort still share one rate limiter.
func (s *Server) providerForProfileEffort(p *db.LLMProfile, effort, agentKey string) (llm.Provider, agent.Config, bool) {
	key := provKey{profileID: p.ID, effort: effort}
	s.provCacheMu.Lock()
	if e := s.provByProfile[key]; e != nil {
		s.provCacheMu.Unlock()
		return e.prov, e.cfg, true
	}
	generation := s.provCacheGen
	s.provCacheMu.Unlock()
	cfg, ok := s.loadProfileConfig(p.ID)
	if !ok {
		return nil, agent.Config{}, false
	}
	cfg = applyEffortToConfig(cfg, effort)
	prov, err := cfg.NewProvider()
	if err != nil {
		log.Printf("[engine] build provider for LLM profile %d failed: %v", p.ID, err)
		return nil, agent.Config{}, false
	}
	// Wrap with recorder, tagged with the effective effort so the LLM record shows
	// what was actually sent (the profile value or an agent override).
	prov = llmrec.Wrap(prov, s.m.PG(), cfg.Model, p.Name, cfg.ThinkingType, cfg.ReasoningEffort, s.m.LLMRecordEnabled)
	prov = bindSideProvider(prov, cfg, p.ID, p.Name)
	s.provCacheMu.Lock()
	if generation != s.provCacheGen {
		s.provCacheMu.Unlock()
		return s.providerForProfileEffort(p, effort, agentKey)
	}
	if e := s.provByProfile[key]; e != nil { // lost the race → keep the winner
		prov, cfg = e.prov, e.cfg
	} else {
		s.provByProfile[key] = &provEntry{prov: prov, cfg: cfg}
		log.Printf("[engine] built provider for LLM profile %d (%s / %s, effort=%q)", p.ID, cfg.Provider(), cfg.Model, cfg.ReasoningEffort)
	}
	s.provCacheMu.Unlock()
	return prov, cfg, true
}

// chatAgentForProfile returns a ChatAgent built for one (agent, LLM profile)
// pair, cached under that pair. Returns nil if the profile is missing or has no
// API key.
func (s *Server) chatAgentForProfile(agentKey string, id int64) *agent.ChatAgent {
	key := chatAgentKey{agentKey: agentKey, profileID: id}
	s.profMu.Lock()
	cached := s.profChatAgents[key]
	s.profMu.Unlock()
	if cached != nil {
		return cached
	}
	prov, cfg, ok := s.providerForAgentProfile(agentKey, id)
	if !ok {
		return nil
	}
	tx := transcript.NewStore(filepath.Join(s.m.dir, "transcripts"))
	ca := agent.NewChatAgent(s.poolForBinding(agentKey, id, prov, cfg), cfg.Model, s.m.dir, tx, cfg.CompactionWindow())
	ca.SetProxy(s.m.ProxyAddr(), s.m.ProxyCACert())
	ca.SetWebSearch(s.m.WebSearchOpts())
	ca.SetGuard(s.chatGuard())
	ca.SetNonStreaming(nonStreamingResolver(cfg))
	ca.SetMaxTokens(maxTokensResolver(cfg))
	ca.SetNoaEnabled(s.m.NoaCompactionEnabled) // 实验功能:noa 上下文压缩(每 run 读)
	s.profMu.Lock()
	if ex := s.profChatAgents[key]; ex != nil { // lost the race → keep the winner
		ca = ex
	} else {
		s.profChatAgents[key] = ca
	}
	s.profMu.Unlock()
	return ca
}

// invalidateProfileAgents drops the per-profile ChatAgent + provider caches so a profile
// save/activate/delete — or an agent's binding change — rebuilds pinned tasks' agents
// (and re-resolves each agent's bound model) on their next round.
func (s *Server) invalidateProfileAgents() {
	s.profMu.Lock()
	s.profChatAgents = map[chatAgentKey]*agent.ChatAgent{}
	s.profMu.Unlock()
	s.provCacheMu.Lock()
	s.provCacheGen++
	s.provByProfile = map[provKey]*provEntry{}
	s.provCacheMu.Unlock()
	s.invalidateTaskAgents()
}

func (s *Server) chatAgentRef() *agent.ChatAgent {
	s.cfgMu.Lock()
	defer s.cfgMu.Unlock()
	return s.chatAgent
}

func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	s.registerSideRoutes(mux)

	// Auth routes — exempt from JWT check (handled in requireAuth)
	mux.HandleFunc("GET /api/auth/status", s.authStatus)
	mux.HandleFunc("POST /api/auth/init", s.authInit)
	mux.HandleFunc("POST /api/auth/login", s.authLogin)
	mux.HandleFunc("POST /api/auth/mfa/verify", s.authMFAVerify)
	mux.HandleFunc("POST /api/auth/change-password", s.authChangePassword)
	mux.HandleFunc("POST /api/auth/logout", s.authLogout)
	mux.HandleFunc("POST /api/auth/revoke-current", s.authRevokeCurrent)
	mux.HandleFunc("POST /api/auth/revoke-all", s.authRevokeAll)

	// RBAC / 审计
	mux.HandleFunc("GET /api/rbac/me", s.rbacMe)
	mux.HandleFunc("GET /api/rbac/metadata", s.rbacMetadata)
	mux.HandleFunc("GET /api/rbac/users", s.rbacListUsers)
	mux.HandleFunc("POST /api/rbac/users", s.rbacCreateUser)
	mux.HandleFunc("PUT /api/rbac/users/{id}", s.rbacUpdateUser)
	mux.HandleFunc("DELETE /api/rbac/users/{id}", s.rbacDeleteUser)
	mux.HandleFunc("GET /api/rbac/roles", s.rbacListRoles)
	mux.HandleFunc("GET /api/audit/logs", s.auditLogs)

	mux.HandleFunc("GET /api/health", s.health)
	// 顶部状态栏（v0.4.136）：CPU/内存/磁盘/运行时长，JWT 鉴权（默认全局鉴权）。
	mux.HandleFunc("GET /api/system/statusbar", s.systemStatusBar)
	// 只读出口状态（v0.4.136）：前端常驻横幅轮询；Peek 语义，不推进轮换。
	mux.HandleFunc("GET /api/egress/status", s.egressStatusPublic)
	mux.HandleFunc("GET /api/stats", s.stats)
	// 侧栏实时态势（S2）：15s 低频轮询的运行任务数/可用出口数。
	mux.HandleFunc("GET /api/sidebar-status", s.sidebarStatus)
	mux.HandleFunc("GET /api/logs", s.getLogs)
	mux.HandleFunc("GET /api/logs/history", s.getLogsHistory)
	mux.HandleFunc("GET /api/logs/stream", s.streamLogs)

	// 页面一键更新。走的是默认的 JWT 鉴权（auth.go 只放行 /api/auth/* 和
	// /api/health），所以这几个改动程序自身的接口天然需要登录。
	mux.HandleFunc("GET /api/update/check", s.updateCheck)
	mux.HandleFunc("POST /api/update/apply", s.updateApply)
	mux.HandleFunc("POST /api/update/rollback", s.updateRollback)
	mux.HandleFunc("GET /api/update/stream", s.updateStream)

	mux.HandleFunc("GET /api/tasks", s.listTasks)
	mux.HandleFunc("POST /api/tasks", s.createTask)
	// 批量建任务（S2）：每行「描述 | 目标」，逐条创建；单条失败不影响其他条目。
	mux.HandleFunc("POST /api/tasks/batch", s.createTasksBatch)
	mux.HandleFunc("GET /api/task-categories", s.pgListTaskCategories)
	mux.HandleFunc("POST /api/task-categories", s.pgCreateTaskCategory)
	mux.HandleFunc("PATCH /api/task-categories/{id}", s.pgRenameTaskCategory)
	mux.HandleFunc("DELETE /api/task-categories/{id}", s.pgDeleteTaskCategory)
	mux.HandleFunc("POST /api/tasks/category/batch", s.updateTasksCategoryBatch)
	mux.HandleFunc("GET /api/planner-templates", s.listPromptTemplates("planner"))
	mux.HandleFunc("POST /api/planner-templates", s.createPromptTemplate("planner"))
	mux.HandleFunc("PUT /api/planner-templates/{id}", s.updatePromptTemplate("planner"))
	mux.HandleFunc("DELETE /api/planner-templates/{id}", s.deletePromptTemplate("planner"))
	mux.HandleFunc("POST /api/planner-templates/{id}/default", s.setDefaultPromptTemplate("planner"))
	mux.HandleFunc("GET /api/worker-templates", s.listPromptTemplates("worker"))
	mux.HandleFunc("POST /api/worker-templates", s.createPromptTemplate("worker"))
	mux.HandleFunc("PUT /api/worker-templates/{id}", s.updatePromptTemplate("worker"))
	mux.HandleFunc("DELETE /api/worker-templates/{id}", s.deletePromptTemplate("worker"))
	mux.HandleFunc("POST /api/worker-templates/{id}/default", s.setDefaultPromptTemplate("worker"))

	mux.HandleFunc("GET /api/task-templates", s.pgListTaskTemplates)
	mux.HandleFunc("POST /api/task-templates", s.pgCreateTaskTemplate)
	mux.HandleFunc("PATCH /api/task-templates/{id}", s.pgUpdateTaskTemplate)
	mux.HandleFunc("DELETE /api/task-templates/{id}", s.pgDeleteTaskTemplate)
	mux.HandleFunc("GET /api/tasks/{id}", s.getTask)
	mux.HandleFunc("PUT /api/tasks/{id}/review/config", s.reviewConfig)
	mux.HandleFunc("GET /api/tasks/{id}/topology", s.getTopology)
	mux.HandleFunc("POST /api/tasks/{id}/topology/nodes", s.upsertTopologyNode)
	mux.HandleFunc("PATCH /api/tasks/{id}/topology/nodes/{ip}", s.upsertTopologyNode)
	mux.HandleFunc("DELETE /api/tasks/{id}/topology/nodes/{ip}", s.deleteTopologyNode)
	mux.HandleFunc("POST /api/tasks/{id}/topology/edges", s.addTopologyEdge)
	mux.HandleFunc("PATCH /api/tasks/{id}/topology/edges/{eid}", s.patchTopologyEdge)
	mux.HandleFunc("DELETE /api/tasks/{id}/topology/edges/{eid}", s.deleteTopologyEdge)
	mux.HandleFunc("POST /api/tasks/{id}/topology/groups", s.addTopologyGroup)
	mux.HandleFunc("PATCH /api/tasks/{id}/topology/groups/{gid}", s.patchTopologyGroup)
	mux.HandleFunc("DELETE /api/tasks/{id}/topology/groups/{gid}", s.deleteTopologyGroup)
	mux.HandleFunc("POST /api/tasks/{id}/topology/notes", s.addTopologyNote)
	mux.HandleFunc("PATCH /api/tasks/{id}/topology/notes/{nid}", s.patchTopologyNote)
	mux.HandleFunc("DELETE /api/tasks/{id}/topology/notes/{nid}", s.deleteTopologyNote)
	// 规划纠偏（S2）：任务绑定会话（幂等复用同一条线程）+ 当前计划快照。
	mux.HandleFunc("GET /api/tasks/{id}/plan-review", s.planReviewGet)
	mux.HandleFunc("POST /api/tasks/{id}/plan-review", s.planReviewCreate)
	mux.HandleFunc("GET /api/tasks/{id}/review/proposed", s.reviewListProposed)
	// 有待审意图的任务汇总（提醒用）：审核开启时 planner 交到 proposed 池，
	// 没有这条汇总，任务会表现为「在跑但没动静」。
	mux.HandleFunc("GET /api/review/pending", s.getReviewPendingSummary)
	mux.HandleFunc("POST /api/tasks/{id}/review/{intentID}/approve", s.reviewApprove)
	mux.HandleFunc("POST /api/tasks/{id}/review/{intentID}/reject", s.reviewReject)
	mux.HandleFunc("PATCH /api/tasks/{id}", s.updateTaskMetadata)
	mux.HandleFunc("PATCH /api/tasks/{id}/category", s.updateTaskCategory)
	// SRC/众测 program profile（v0.4.112）：任务级元数据，不是任务授权范围
	mux.HandleFunc("GET /api/tasks/{id}/program-profile", s.getTaskProgramProfile)
	mux.HandleFunc("PUT /api/tasks/{id}/program-profile", s.putTaskProgramProfile)
	// 任务级多角色凭据池（v0.4.120 #24）：秘密只存 DB，接口不回显
	mux.HandleFunc("GET /api/tasks/{id}/credentials", s.pgTaskCredentials)
	mux.HandleFunc("POST /api/tasks/{id}/credentials", s.pgCreateTaskCredential)
	mux.HandleFunc("PUT /api/tasks/{id}/credentials/{cid}", s.pgUpdateTaskCredential)
	mux.HandleFunc("DELETE /api/tasks/{id}/credentials/{cid}", s.pgDeleteTaskCredential)
	mux.HandleFunc("POST /api/tasks/{id}/credentials/{cid}/check", s.pgCheckTaskCredential)
	// 任务级资产拦截/允许规则
	mux.HandleFunc("GET /api/tasks/{id}/intercept-rules", s.taskInterceptListRules)
	mux.HandleFunc("POST /api/tasks/{id}/intercept-rules", s.taskInterceptCreateRule)
	mux.HandleFunc("PUT /api/tasks/{id}/intercept-rules/{rid}", s.taskInterceptUpdateRule)
	mux.HandleFunc("DELETE /api/tasks/{id}/intercept-rules/{rid}", s.taskInterceptDeleteRule)
	mux.HandleFunc("POST /api/tasks/{id}/intercept-rules/{rid}/toggle", s.taskInterceptToggleRule)
	mux.HandleFunc("POST /api/tasks/control/batch", s.controlTasksBatch)
	// 超时任务重启（issue #110）：timeout → running 续跑，图谱/发现保留。
	mux.HandleFunc("POST /api/tasks/{id}/restart", s.restartTask)
	mux.HandleFunc("GET /api/task-archives", s.listTaskArchives)
	mux.HandleFunc("GET /api/task-archives/{id}", s.getTaskArchive)
	mux.HandleFunc("POST /api/tasks/{id}/archive", s.queueTaskArchive)
	mux.HandleFunc("POST /api/tasks/archive/batch", s.queueTaskArchivesBatch)
	mux.HandleFunc("POST /api/task-archives/{id}/restore", s.queueTaskArchiveRestore)
	mux.HandleFunc("POST /api/task-archives/restore/batch", s.restoreTaskArchivesBatch)
	mux.HandleFunc("DELETE /api/task-archives/{id}", s.queueTaskArchiveDelete)
	mux.HandleFunc("POST /api/task-archives/delete/batch", s.deleteTaskArchivesBatch)
	mux.HandleFunc("GET /api/tasks/{id}/coverage", s.taskCoverage)
	mux.HandleFunc("GET /api/tasks/{id}/retest-candidates", s.taskRetestCandidates) // 批量复测候选+最新复测状态（v0.4.27）
	mux.HandleFunc("GET /api/tasks/{id}/coverage-graph", s.taskCoverageGraph)
	mux.HandleFunc("GET /api/tasks/{id}/asset-refs", s.taskAssetRefs)
	mux.HandleFunc("POST /api/tasks/{id}/assets", s.attachTaskAssets)
	mux.HandleFunc("DELETE /api/tasks/{id}/assets/{assetID}", s.detachTaskAsset)
	mux.HandleFunc("GET /api/tasks/{id}/intent-assets", s.taskIntentAssets)

	// 工作空间文件管理器（针对 workDir）
	mux.HandleFunc("GET /api/workspace/list", s.wsList)
	mux.HandleFunc("GET /api/workspace/read", s.wsRead)
	mux.HandleFunc("POST /api/workspace/write", s.wsWrite)
	mux.HandleFunc("POST /api/workspace/mkdir", s.wsMkdir)
	mux.HandleFunc("DELETE /api/workspace/delete", s.wsDelete)
	mux.HandleFunc("GET /api/workspace/download", s.wsDownload)
	mux.HandleFunc("POST /api/workspace/upload", s.wsUpload)
	mux.HandleFunc("GET /api/tasks/{id}/scope", s.taskScopeList)
	mux.HandleFunc("POST /api/tasks/{id}/scope", s.taskScopeAdd)
	mux.HandleFunc("DELETE /api/tasks/{id}/scope/{sid}", s.taskScopeDelete)
	mux.HandleFunc("POST /api/tasks/{id}/scope/{sid}/approve", s.taskScopeApprove) // S1:运营者批准 agent 范围申请
	mux.HandleFunc("POST /api/tasks/{id}/scope/{sid}/reject", s.taskScopeReject)   // S1:拒绝申请(同值重申报错)
	mux.HandleFunc("GET /api/tasks/{id}/egress", s.taskEgress) // issue #39：只读出口回执
	mux.HandleFunc("GET /api/tasks/{id}/quarantine", s.taskQuarantineList)         // S1b:范围外资产隔离区
	mux.HandleFunc("DELETE /api/tasks/{id}/quarantine/{qid}", s.taskQuarantineDelete)
	mux.HandleFunc("GET /api/tasks/{id}/scope-violations", s.taskScopeViolations)  // S2:越界记账(最近记录+24h 计数)
	mux.HandleFunc("GET /api/tasks/{id}/goals", s.listGoals)                       // 目标管理:列出本任务全部目标
	mux.HandleFunc("POST /api/tasks/{id}/goals", s.addGoal)                        // 目标管理:人工新增目标(复活任务)
	mux.HandleFunc("PATCH /api/tasks/{id}/goals/{gid}", s.editGoal)                // 目标管理:修改目标(复活任务)
	mux.HandleFunc("DELETE /api/tasks/{id}/goals/{gid}", s.deleteGoal)             // 目标管理:硬删除目标(不复活)
	mux.HandleFunc("GET /api/tasks/{id}/constraints", s.listConstraints)           // 约束管理:列出本任务操作约束
	mux.HandleFunc("POST /api/tasks/{id}/constraints", s.addConstraint)            // 约束管理:新增约束(不通知 planner)
	mux.HandleFunc("PATCH /api/tasks/{id}/constraints/{cid}", s.editConstraint)    // 约束管理:修改约束
	mux.HandleFunc("DELETE /api/tasks/{id}/constraints/{cid}", s.deleteConstraint) // 约束管理:删除约束
	mux.HandleFunc("POST /api/tasks/{id}/control", s.control)
	mux.HandleFunc("POST /api/tasks/{id}/finish", s.finishTaskManual) // 人工结束任务收口（autopilot 无限循环修复，批四 P1）
	mux.HandleFunc("POST /api/tasks/{id}/autopilot", s.taskAutopilot) // 一键自主推进（开关 + 可选恢复）
	mux.HandleFunc("GET /api/tasks/{id}/autopilot/events", s.taskAutopilotEvents) // 自主推进事件时间线（v0.4.68 补页面）
	mux.HandleFunc("PUT /api/tasks/{id}/llm", s.updateTaskLLMProfiles)
	mux.HandleFunc("GET /api/tasks/{id}/llm/resolution", s.taskLLMResolutionHandler)
	mux.HandleFunc("POST /api/tasks/{id}/intents/{iid}/control", s.controlIntent)
	mux.HandleFunc("POST /api/tasks/{id}/intents/{iid}/messages", s.sendWorkerMessage)
	mux.HandleFunc("POST /api/tasks/{id}/intents/{iid}/rerun", s.rerunIntent)    // 重跑单条 blocked/exhausted/stopped 意图
	mux.HandleFunc("POST /api/tasks/{id}/intents/rerun-blocked", s.rerunBlocked) // 批量重跑本任务全部 blocked 意图
	mux.HandleFunc("POST /api/active", s.setActive)

	mux.HandleFunc("GET /api/version", s.version)
	mux.HandleFunc("GET /api/llm", s.getLLM)
	mux.HandleFunc("POST /api/llm", s.setLLM)
	mux.HandleFunc("POST /api/llm/test", s.testLLM)

	// asset system
	mux.HandleFunc("GET /api/assets", s.listAssets)
	mux.HandleFunc("GET /api/assets/export", s.exportAssets)
	mux.HandleFunc("GET /api/assets/counts", s.assetCounts)
	mux.HandleFunc("POST /api/assets", s.insertAssets)
	mux.HandleFunc("DELETE /api/assets", s.deleteAssets)

	// company system
	mux.HandleFunc("GET /api/companies", s.listCompanies)
	mux.HandleFunc("POST /api/companies", s.createCompany)
	mux.HandleFunc("GET /api/companies/{id}", s.getCompany)
	mux.HandleFunc("DELETE /api/companies/{id}", s.deleteCompany)
	mux.HandleFunc("POST /api/companies/{id}/scope", s.addCompanyScope)
	mux.HandleFunc("POST /api/companies/{id}/scope/{sid}/approve", s.companyScopeApprove) // S1b:企业范围审批
	mux.HandleFunc("POST /api/companies/{id}/scope/{sid}/reject", s.companyScopeReject)
	mux.HandleFunc("POST /api/companies/reattribute", s.reattribute)

	mux.HandleFunc("GET /api/exploration/frontier", s.frontier)
	mux.HandleFunc("GET /api/exploration/findings", s.findings)
	mux.HandleFunc("GET /api/exploration/findings/groups", s.findingGroups)
	mux.HandleFunc("GET /api/exploration/findings/asset-tree", s.findingAssetTree)
	mux.HandleFunc("GET /api/exploration/findings/stats", s.findingStats)
	mux.HandleFunc("GET /api/exploration/findings/export", s.findingsExport)
	s.registerFindingTraffic(mux)
	mux.HandleFunc("GET /api/exploration/findings/{id}", s.getFinding)
	mux.HandleFunc("GET /api/exploration/findings/{id}/lineage", s.findingLineage)
	mux.HandleFunc("POST /api/exploration/findings/{id}/deepen", s.deepenFinding)
	mux.HandleFunc("GET /api/exploration/findings/{id}/retests", s.listFindingRetests)
	mux.HandleFunc("GET /api/exploration/findings/retests/active", s.listActiveFindingRetests)
	mux.HandleFunc("POST /api/exploration/findings/{id}/retests", s.startFindingRetest)
	mux.HandleFunc("PATCH /api/exploration/findings/{id}", s.patchFinding)
	mux.HandleFunc("DELETE /api/exploration/findings/{id}", s.deleteFinding)
	mux.HandleFunc("GET /api/exploration/intents", s.intents)
	mux.HandleFunc("GET /api/exploration/graph", s.explorationGraph)
	mux.HandleFunc("GET /api/exploration/nodes", s.explorationNodes)
	mux.HandleFunc("GET /api/exploration/activity", s.activity)
	mux.HandleFunc("GET /api/exploration/activity/history", s.activityHistory)
	mux.HandleFunc("GET /api/exploration/main-sessions", s.mainSessions)
	mux.HandleFunc("POST /api/exploration/main-session/new", s.newMainSession)
	mux.HandleFunc("GET /api/exploration/activity/stream", s.streamActivity)
	mux.HandleFunc("GET /api/exploration/activity/{seq}", s.activityDetail)
	mux.HandleFunc("GET /api/exploration/tokens", s.tokenStats)
	mux.HandleFunc("GET /api/tokens/daily", s.tokenDailyStats)
	mux.HandleFunc("GET /api/tokens/conversations", s.conversationTokens)
	mux.HandleFunc("GET /api/tokens/usage", s.pgUsageStats)            // 全局 llm_usage 聚合（仪表盘新版视图）
	mux.HandleFunc("GET /api/tokens/cost", s.pgUsageCost)              // 成本估算（内置参考价，?task= 看单任务）
	mux.HandleFunc("POST /api/tasks/{id}/auth-check", s.taskAuthCheck) // 登录凭据自检（真实发一次登录请求）
	// 证据附件（v0.5.0）：列表 / 单文件下载 / 证据包 zip。
	mux.HandleFunc("GET /api/tasks/{id}/artifacts", s.listTaskArtifacts)
	mux.HandleFunc("PATCH /api/tasks/{id}/artifacts/{aid}", s.patchTaskArtifact)    // 改归属（任务级 ↔ 漏洞）
	mux.HandleFunc("DELETE /api/tasks/{id}/artifacts/{aid}", s.deleteTaskArtifact)  // 删除附件（#50：释放配额）
	mux.HandleFunc("POST /api/tasks/{id}/artifacts/scan", s.scanTaskArtifacts)      // 历史目录补登记
	mux.HandleFunc("POST /api/tasks/{id}/artifacts/auto-bind", s.autoBindArtifacts) // 智能关联（v0.4.42）
	mux.HandleFunc("GET /api/tasks/{id}/artifacts/export", s.exportTaskArtifacts)
	mux.HandleFunc("GET /api/tasks/{id}/artifacts/{aid}", s.serveTaskArtifact)
	mux.HandleFunc("GET /api/tasks/{id}/artifacts/{aid}/preview/{page}", s.serveArtifactPreview)
	mux.HandleFunc("GET /api/tasks/{id}/artifacts/{aid}/data-preview", s.serveArtifactDataPreview) // 数据文件在线查看（v0.4.41）
	mux.HandleFunc("POST /api/tasks/{id}/artifacts/{aid}/preview", s.regenerateArtifactPreview)

	mux.HandleFunc("GET /api/audit", s.getAudit)
	mux.HandleFunc("POST /api/gc", s.gc)
	mux.HandleFunc("GET /api/traffic", s.getTraffic)
	mux.HandleFunc("GET /api/traffic/hosts", s.getTrafficHosts)
	mux.HandleFunc("DELETE /api/traffic", s.deleteTraffic)
	mux.HandleFunc("DELETE /api/traffic/hosts", s.deleteTrafficHosts)
	mux.HandleFunc("DELETE /api/traffic/all", s.deleteAllTraffic)
	mux.HandleFunc("GET /api/traffic/retention", s.getTrafficRetention)
	mux.HandleFunc("POST /api/traffic/retention", s.runTrafficRetentionHandler)
	mux.HandleFunc("GET /api/cleanup/jobs", s.listCleanupJobs)
	mux.HandleFunc("POST /api/cleanup/jobs/{id}/retry", s.retryCleanupJob)
	mux.HandleFunc("GET /api/traffic/exchange", s.getTrafficExchange)
	mux.HandleFunc("GET /api/traffic/blob", s.getTrafficBlob)
	mux.HandleFunc("GET /api/commands", s.pgListCommands)
	mux.HandleFunc("GET /api/commands/stats", s.pgToolStats) // 按工具聚合调用次数
	mux.HandleFunc("GET /api/llm/records", s.pgListLLMRecords)
	mux.HandleFunc("DELETE /api/llm/records", s.pgDeleteLLMRecords)
	mux.HandleFunc("GET /api/llm/records/tasks", s.pgLLMTasks)
	mux.HandleFunc("GET /api/llm/records/by-model", s.pgTokenByModel) // 按模型聚合本任务 token 用量
	mux.HandleFunc("GET /api/llm/records/{id}", s.pgGetLLMRecord)
	mux.HandleFunc("GET /api/settings", s.getSettings)
	// 资产测绘 API 凭据（FOFA/Hunter/Quake）：key 只存平台侧，接口只回 has_key。
	// VPS 跳板台账：私钥/口令平台托管，接口只回掩码。
	mux.HandleFunc("GET /api/vps", s.listVPS)
	mux.HandleFunc("POST /api/vps", s.createVPS)
	mux.HandleFunc("PATCH /api/vps/{id}", s.updateVPS)
	mux.HandleFunc("DELETE /api/vps/{id}", s.deleteVPS)
	mux.HandleFunc("POST /api/vps/{id}/check", s.checkVPS)
	// 反弹 shell handler（penelope）：操作面等同 C2，RBAC 映射到 c2 模块。
	mux.HandleFunc("GET /api/reverse/status", s.reverseStatus)
	mux.HandleFunc("POST /api/reverse/listen", s.reverseListen)
	mux.HandleFunc("POST /api/reverse/stop", s.reverseStop)
	// 仪表盘系统资源（CPU/内存/磁盘 + 走势）；只读，viewer 可见。
	mux.HandleFunc("GET /api/system-resources", s.getSystemResources)
	// 内置武器库状态（A 轨四库条数）；只读。
	mux.HandleFunc("GET /api/kb", s.getKBStatus)
	mux.HandleFunc("GET /api/recon-keys", s.getReconKeys)
	mux.HandleFunc("PUT /api/recon-keys", s.putReconKeys)
	mux.HandleFunc("POST /api/recon-keys/test", s.testReconKey)
	mux.HandleFunc("PUT /api/settings", s.putSettings)
	// 资源自适应（v0.4.123，默认关闭）：容量探测、计划查看与手工重算。
	mux.HandleFunc("GET /api/resource", s.resourceGet)
	mux.HandleFunc("PUT /api/resource", s.resourcePut)
	mux.HandleFunc("POST /api/resource/retune", s.resourceRetune)
	// 内置 HTTPS / 证书管理（v0.4.123，默认 off）。私钥永不出 API。
	mux.HandleFunc("GET /api/tls/status", s.tlsStatus)
	mux.HandleFunc("PUT /api/tls/settings", s.tlsSaveSettings)
	// 管理面加固（issue #34）：Host 白名单/路径前缀，边界变更要求当前密码。
	mux.HandleFunc("GET /api/admin/hardening", s.adminHardeningGet)
	mux.HandleFunc("PUT /api/admin/hardening", s.adminHardeningPut)
	// TOTP 第二因子（issue #34）：管理端点受 requireAuth；登录验证走 /api/auth/。
	mux.HandleFunc("GET /api/mfa/status", s.mfaStatus)
	mux.HandleFunc("POST /api/mfa/setup", s.mfaSetup)
	mux.HandleFunc("POST /api/mfa/enable", s.mfaEnable)
	mux.HandleFunc("POST /api/mfa/disable", s.mfaDisable)
	mux.HandleFunc("POST /api/mfa/recovery-codes/regenerate", s.mfaRegenerateRecovery)
	mux.HandleFunc("POST /api/tls/import", s.tlsImport)
	mux.HandleFunc("POST /api/tls/selfsigned", s.tlsSelfSigned)
	mux.HandleFunc("POST /api/tls/acme", s.tlsACMECreate)
	mux.HandleFunc("POST /api/tls/acme/cancel", s.tlsACMECancel)
	mux.HandleFunc("GET /api/tls/ca.pem", s.tlsCA)
	mux.HandleFunc("POST /api/tls/restart", s.tlsRestart)
	// 漏洞 IM 推送。渠道是「多实例 + 各自过滤规则」的资源，因此独立成一组
	// REST 接口，而不是塞进扁平的 /api/settings 键值里。
	mux.HandleFunc("GET /api/notify/meta", s.notifyMeta)
	mux.HandleFunc("GET /api/notify/channels", s.notifyListChannels)
	mux.HandleFunc("POST /api/notify/channels", s.notifyCreateChannel)
	mux.HandleFunc("PATCH /api/notify/channels/{id}", s.notifyUpdateChannel)
	mux.HandleFunc("DELETE /api/notify/channels/{id}", s.notifyDeleteChannel)
	mux.HandleFunc("POST /api/notify/channels/{id}/test", s.notifyTestChannel)
	mux.HandleFunc("GET /api/notify/deliveries", s.notifyListDeliveries)
	mux.HandleFunc("POST /api/notify/deliveries/{id}/retry", s.notifyRetryDelivery)
	mux.HandleFunc("GET /api/vulnintel/status", s.vulnintelStatus)
	mux.HandleFunc("PUT /api/vulnintel/config", s.vulnintelSaveConfig)
	mux.HandleFunc("POST /api/vulnintel/sync", s.vulnintelSyncNow)
	mux.HandleFunc("POST /api/vulnintel/sync/cancel", s.vulnintelSyncCancel)
	mux.HandleFunc("POST /api/vulnintel/probe", s.vulnintelProbe)
	mux.HandleFunc("GET /api/proxypool", s.proxyPoolGet)
	mux.HandleFunc("PUT /api/proxypool", s.proxyPoolPut)
	mux.HandleFunc("POST /api/proxypool/bulk", s.proxyPoolBulk)
	mux.HandleFunc("POST /api/proxypool/check", s.proxyPoolCheck)
	// 前端「Clash 节点管理 → 拉取订阅」依赖此路由；上游漏注册会导致 404。
	mux.HandleFunc("POST /api/proxypool/subscription/fetch", s.proxyPoolSubscriptionFetch)
	// 「检测本机 Clash」入口；上游同样漏注册，前端点击必然 404。
	mux.HandleFunc("POST /api/proxypool/detect-local", s.proxyPoolDetectLocal)
	mux.HandleFunc("GET /api/proxypool/mihomo", s.proxyPoolMihomoStatus)
	mux.HandleFunc("GET /api/proxypool/mihomo/config", s.proxyPoolMihomoConfig)
	mux.HandleFunc("POST /api/proxypool/mihomo/install", s.proxyPoolMihomoInstall)
	mux.HandleFunc("POST /api/proxypool/mihomo/start", s.proxyPoolMihomoStart)
	mux.HandleFunc("POST /api/proxypool/mihomo/delays", s.proxyPoolMihomoDelays)
	mux.HandleFunc("POST /api/proxypool/mihomo/stop", s.proxyPoolMihomoStop)
	mux.HandleFunc("GET /api/egress/ssh", s.listSSHProviders)
	mux.HandleFunc("POST /api/egress/ssh", s.createSSHProvider)
	mux.HandleFunc("DELETE /api/egress/ssh/{id}", s.deleteSSHProvider)
	mux.HandleFunc("POST /api/egress/ssh/{id}/start", s.startSSHProvider)
	mux.HandleFunc("POST /api/egress/ssh/{id}/stop", s.stopSSHProvider)
	mux.HandleFunc("POST /api/egress/ssh/{id}/use", s.useSSHProvider)
	mux.HandleFunc("GET /api/diagnostics/export", s.handleDiagnosticsExport)
	mux.HandleFunc("POST /api/settings/web-search/test", s.testWebSearch)
	mux.HandleFunc("GET /api/credentials/intranet", s.getIntranetCredentials)
	// WebShell 台账（上游 v0.4.124）：登记 / 列表 / 详情 / 编辑 / 删除 / 执行 /
	// 探活 / 资产关联 / 审计。执行统一走 Manager 出口链。
	// 内网会话（ARTEX 0.4.8 会话子系统移植）：RBAC 复用 task 权限（/sessions 前缀
	// 已在 permissionForRequest 映射），operator+ 可读可执行，viewer 只读。
	mux.HandleFunc("GET /api/sessions", s.listIntranetSessions)
	mux.HandleFunc("POST /api/sessions", s.createIntranetSession)
	mux.HandleFunc("GET /api/sessions/{id}", s.getIntranetSession)
	mux.HandleFunc("DELETE /api/sessions/{id}", s.deleteIntranetSession)
	mux.HandleFunc("GET /api/sessions/{id}/commands", s.listIntranetSessionCommands)
	mux.HandleFunc("POST /api/sessions/{id}/exec", s.execIntranetSession)
	mux.HandleFunc("POST /api/sessions/{id}/read", s.readIntranetSessionFile)
	mux.HandleFunc("POST /api/sessions/{id}/write", s.writeIntranetSessionFile)
	mux.HandleFunc("POST /api/sessions/{id}/fileop", s.fileopIntranetSession)
	mux.HandleFunc("POST /api/sessions/{id}/list", s.listIntranetSessionDir)
	mux.HandleFunc("POST /api/sessions/{id}/probe", s.probeIntranetSession)
	// 外网→内网任务移交（ARTEX 0.4.8）：同一会话重复交接返回已有子任务。
	mux.HandleFunc("POST /api/sessions/{id}/handoff", s.sessionHandoff)
	// 未授权网段审批（ARTEX 0.4.8 期 4）：发现侧按 /24、/48 登记，人工批准后扩 scope。
	mux.HandleFunc("GET /api/tasks/{id}/pending-scope", s.listPendingScope)
	mux.HandleFunc("POST /api/tasks/{id}/pending-scope/approve-all", s.approveAllPendingScope)
	mux.HandleFunc("POST /api/pending-scope/{id}/decide", s.decidePendingScope)
	// 多层代理隧道（ARTEX 0.4.8 移植）：部署/列表/探活/回收。全部按任务隔离并
	// 校验会话归属与 task_scope；RBAC 跟随 task 读写权限。
	mux.HandleFunc("GET /api/tunnels", s.listTunnels)
	mux.HandleFunc("POST /api/tunnels", s.createTunnel)
	mux.HandleFunc("POST /api/tunnels/{id}/probe", s.probeTunnel)
	mux.HandleFunc("POST /api/tunnels/{id}/teardown", s.teardownTunnel)

	mux.HandleFunc("GET /api/webshells", s.listWebshells)
	mux.HandleFunc("POST /api/webshells", s.createWebshell)
	mux.HandleFunc("POST /api/webshells/probe-all", s.probeAllWebshells)
	mux.HandleFunc("GET /api/webshells/{id}", s.getWebshell)
	mux.HandleFunc("PUT /api/webshells/{id}", s.updateWebshell)
	mux.HandleFunc("DELETE /api/webshells/{id}", s.deleteWebshell)
	mux.HandleFunc("POST /api/webshells/{id}/exec", s.execWebshell)
	mux.HandleFunc("POST /api/webshells/{id}/probe", s.probeWebshell)
	mux.HandleFunc("POST /api/webshells/{id}/register-asset", s.registerWebshellAsset)
	mux.HandleFunc("GET /api/webshells/{id}/audit", s.webshellAudit)
	mux.HandleFunc("GET /api/knowledge", s.listKnowledge)
	mux.HandleFunc("POST /api/knowledge", s.createKnowledge)
	mux.HandleFunc("POST /api/knowledge/upload", s.uploadKnowledge)
	mux.HandleFunc("GET /api/knowledge/categories", s.knowledgeCategories)
	mux.HandleFunc("POST /api/knowledge/search", s.searchKnowledge)
	mux.HandleFunc("GET /api/knowledge/logs", s.knowledgeLogs)
	mux.HandleFunc("GET /api/knowledge/config", s.getKnowledgeConfig)
	mux.HandleFunc("PUT /api/knowledge/config", s.saveKnowledgeConfig)
	mux.HandleFunc("POST /api/knowledge/config/test", s.testKnowledgeEmbedder)
	mux.HandleFunc("POST /api/knowledge/reindex", s.reindexKnowledge)
	mux.HandleFunc("GET /api/knowledge/{id}", s.getKnowledge)
	mux.HandleFunc("PUT /api/knowledge/{id}", s.updateKnowledge)
	mux.HandleFunc("DELETE /api/knowledge/{id}", s.deleteKnowledge)

	mux.HandleFunc("GET /api/report", s.getReport)
	mux.HandleFunc("GET /api/report-settings", s.getReportSettings)
	mux.HandleFunc("PUT /api/report-settings", s.putReportSettings)
	mux.HandleFunc("GET /api/report-templates", s.listReportTemplates)
	mux.HandleFunc("POST /api/report-templates", s.createReportTemplate)
	mux.HandleFunc("PUT /api/report-templates/{id}", s.updateReportTemplate)
	mux.HandleFunc("DELETE /api/report-templates/{id}", s.deleteReportTemplate)
	mux.HandleFunc("POST /api/report-assets/logo", s.uploadReportLogo)
	mux.HandleFunc("GET /api/report-assets/{file}", s.serveReportAsset)
	mux.HandleFunc("GET /api/reports", s.listReports)
	mux.HandleFunc("POST /api/reports/generate", s.generateReportHandler)
	mux.HandleFunc("GET /api/reports/{id}", s.getReportStatus)
	mux.HandleFunc("GET /api/reports/{id}/download", s.downloadReport)
	mux.HandleFunc("DELETE /api/reports/{id}", s.deleteReport)
	mux.HandleFunc("GET /api/findings/{id}/enrichment", s.getFindingEnrichment)
	mux.HandleFunc("POST /api/findings/{id}/enrich", s.enrichFindingHandler)
	mux.HandleFunc("PUT /api/findings/{id}/enrichment", s.putFindingEnrichment)
	mux.HandleFunc("PUT /api/findings/{id}/reproduction", s.putFindingReproduction)
	mux.HandleFunc("GET /api/report/export", s.exportTaskDocx)
	mux.HandleFunc("GET /api/findings/{id}/export", s.exportFindingDocx)
	mux.HandleFunc("GET /api/tools/inventory", s.toolsInventory)
	// 宿主环境:体检(含一键安装可用性)+ 一键安装(经特权助手 pojun-hostd)
	mux.HandleFunc("GET /api/hostenv/status", s.hostenvStatus)
	mux.HandleFunc("GET /api/c2/config", s.c2ConfigGet)
	mux.HandleFunc("PUT /api/c2/config", s.c2ConfigPut)
	// Payload Lab（模板/编码/哈希/自检；admin-only，映射见 rbac_enforce.go）。
	mux.HandleFunc("GET /api/payload-lab/templates", s.payloadLabTemplates)
	mux.HandleFunc("POST /api/payload-lab/build", s.payloadLabBuild)
	mux.HandleFunc("GET /api/payload-lab/builds", s.payloadLabBuilds)
	mux.HandleFunc("GET /api/payload-lab/builds/{id}/download", s.payloadLabDownload)
	mux.HandleFunc("POST /api/payload-lab/scan", s.payloadLabScan)
	// 原生 C2（HTTP Beacon / 脚本植入体；admin-only，映射见 rbac_enforce.go）。
	// 公网 beacon 端点在监听器自己的端口上，不经过 requireAuth；这里全部是
	// 管理员 JWT 接口。注册只落 pending，必须 approve 才上线。
	mux.HandleFunc("GET /api/c2n/listeners", s.c2ListListeners)
	mux.HandleFunc("POST /api/c2n/listeners", s.c2CreateListener)
	mux.HandleFunc("POST /api/c2n/listeners/{id}/start", s.c2StartListener)
	mux.HandleFunc("POST /api/c2n/listeners/{id}/stop", s.c2StopListener)
	mux.HandleFunc("DELETE /api/c2n/listeners/{id}", s.c2DeleteListener)
	mux.HandleFunc("POST /api/c2n/listeners/{id}/payload", s.c2GeneratePayload)
	mux.HandleFunc("GET /api/c2n/sessions", s.c2ListSessions)
	mux.HandleFunc("POST /api/c2n/sessions/{id}/approve", s.c2SessionApprove)
	mux.HandleFunc("GET /api/c2n/sessions/{id}/tasks", s.c2SessionTasks)
	mux.HandleFunc("POST /api/c2n/sessions/{id}/tasks", s.c2SessionTasks)
	mux.HandleFunc("POST /api/c2n/tasks/{id}/approve", s.c2TaskApprove)
	mux.HandleFunc("POST /api/c2n/tasks/{id}/cancel", s.c2TaskCancel)
	mux.HandleFunc("GET /api/c2n/events", s.c2ListEvents)
	mux.HandleFunc("GET /api/listeners", s.listenerList)
	mux.HandleFunc("POST /api/listeners", s.listenerStart)
	mux.HandleFunc("GET /api/listeners/{name}", s.listenerSessions)
	mux.HandleFunc("POST /api/listeners/{name}/stop", s.listenerStop)
	mux.HandleFunc("PUT /api/hostenv/sources", s.hostenvSaveSources)
	mux.HandleFunc("POST /api/hostenv/install", s.hostenvInstall)
	mux.HandleFunc("POST /api/hostenv/install-batch", s.hostenvInstallBatch)
	mux.HandleFunc("GET /api/hostenv/jobs/{id}", s.hostenvJob)
	mux.HandleFunc("POST /api/hostenv/jobs/{id}/cancel", s.hostenvCancel)
	mux.HandleFunc("POST /api/hostenv/proxy-check", s.hostenvProxyCheck)
	// AI 环境修复：全局 hostfix 会话的幂等入口；消息发送复用既有会话链路。
	mux.HandleFunc("GET /api/hostenv/fix", s.hostFixGet)
	mux.HandleFunc("POST /api/hostenv/fix", s.hostFixCreate)
	mux.HandleFunc("GET /api/chat/mentions", s.searchChatMentions)
	mux.HandleFunc("POST /api/chat", s.chat)
	mux.HandleFunc("POST /api/chat/upload", s.chatUpload) // 方式1 文件上传:落到会话/任务工作目录 uploads/
	mux.HandleFunc("GET /api/tasks/{id}/chat/status", s.taskChatStatus)
	mux.HandleFunc("POST /api/tasks/{id}/chat/stop", s.stopChat)

	// --- 管理后台 API (PostgreSQL 数据源; 新版数据库与管理后台方案) ---
	mux.HandleFunc("DELETE /api/tasks/{id}", s.pgDeleteTask)
	// Agents
	// conversations (chat page)
	mux.HandleFunc("GET /api/conversations", s.pgListConversations)
	mux.HandleFunc("POST /api/conversations", s.pgCreateConversation)
	mux.HandleFunc("POST /api/conversations/delete/batch", s.pgDeleteConversationsBatch)
	mux.HandleFunc("PATCH /api/conversations/{id}", s.pgRenameConversation)
	mux.HandleFunc("PATCH /api/conversations/{id}/profile", s.pgUpdateConversation)
	mux.HandleFunc("DELETE /api/conversations/{id}", s.pgDeleteConversation)
	mux.HandleFunc("GET /api/conversations/{id}/messages", s.pgConversationMessages)
	mux.HandleFunc("POST /api/conversations/{id}/messages", s.pgSendConversationMessage)
	mux.HandleFunc("POST /api/conversations/{id}/stop", s.pgStopConversation)
	mux.HandleFunc("GET /api/conversations/{id}/messages/{seq}", s.pgConversationMsgDetail)

	mux.HandleFunc("GET /api/agents", s.pgListAgents)
	mux.HandleFunc("POST /api/agents", s.pgCreateAgent)
	mux.HandleFunc("GET /api/agents/{key}", s.pgGetAgent)
	mux.HandleFunc("PATCH /api/agents/{key}", s.pgUpdateAgent)
	mux.HandleFunc("DELETE /api/agents/{key}", s.pgDeleteAgent)
	mux.HandleFunc("PUT /api/agents/{key}/config", s.pgSaveAgentConfig)
	mux.HandleFunc("PUT /api/agents/{key}/prompt", s.pgSavePrompt)
	mux.HandleFunc("POST /api/agents/{key}/prompt/reset", s.pgResetPrompt)
	mux.HandleFunc("PUT /api/agents/{key}/wrapup", s.pgSaveWrapup)
	mux.HandleFunc("POST /api/agents/{key}/wrapup/reset", s.pgResetWrapup)
	mux.HandleFunc("PUT /api/agents/{key}/wrapup/task-timeout", s.pgSaveTaskTimeoutWrapup)
	mux.HandleFunc("POST /api/agents/{key}/wrapup/task-timeout/reset", s.pgResetTaskTimeoutWrapup)
	mux.HandleFunc("GET /api/agents/{key}/triggers", s.pgListTriggers)
	mux.HandleFunc("POST /api/agents/{key}/triggers", s.pgCreateTrigger)
	mux.HandleFunc("PATCH /api/triggers/{id}", s.pgUpdateTrigger)
	mux.HandleFunc("DELETE /api/triggers/{id}", s.pgDeleteTrigger)
	mux.HandleFunc("GET /api/agents/{key}/prompts", s.pgListPromptVersions)
	mux.HandleFunc("GET /api/agents/{key}/variables", s.pgPromptVars)
	// 内置提示词模板库（ARTEX 0.4.8 原文）：编辑器「套用模板」下拉用，只读。
	mux.HandleFunc("GET /api/agents/{key}/prompt-presets", s.pgPromptPresets)
	mux.HandleFunc("POST /api/agents/{key}/prompt/preview", s.pgPreviewPrompt)
	mux.HandleFunc("GET /api/agents/{key}/visibility", s.pgGetAgentVisibility)
	mux.HandleFunc("PUT /api/agents/{key}/visibility", s.pgSetAgentVisibility)
	// Agent × LLM：每个 Agent 对单个配置的思考强度覆盖，以及只读选路视图。
	mux.HandleFunc("GET /api/agents/{key}/llm-effort-overrides", s.pgAgentEffortOverrides)
	mux.HandleFunc("PUT /api/agents/{key}/llm-effort-overrides/{profile_id}", s.pgSaveAgentEffortOverride)
	mux.HandleFunc("DELETE /api/agents/{key}/llm-effort-overrides/{profile_id}", s.pgDeleteAgentEffortOverride)
	mux.HandleFunc("GET /api/agents/{key}/llm-route", s.pgAgentLLMRoute)
	// (Agent × LLM 配置) 独立提示词覆盖：无行=继承；空正文=本 Agent 不注入；
	// 非空=覆盖默认。覆盖不受 prompt_apply_inherited 限制。
	mux.HandleFunc("GET /api/agents/{key}/llm-prompt-overrides", s.pgAgentPromptOverrides)
	mux.HandleFunc("PUT /api/agents/{key}/llm-prompt-overrides/{profile_id}", s.pgSaveAgentPromptOverride)
	mux.HandleFunc("DELETE /api/agents/{key}/llm-prompt-overrides/{profile_id}", s.pgDeleteAgentPromptOverride)
	mux.HandleFunc("GET /api/agents/{key}/prompt/chain", s.pgAgentPromptChain)
	// 内置工具目录（描述/参数默认值可改、按 agent 绑定；key 与 handler 在代码层）
	mux.HandleFunc("GET /api/tools", s.pgListTools)
	mux.HandleFunc("PUT /api/tools/{key}", s.pgUpdateTool)
	mux.HandleFunc("POST /api/tools/custom", s.pgCreateCustomTool)
	mux.HandleFunc("POST /api/tools/custom/test", s.pgTestCustomTool)
	mux.HandleFunc("PUT /api/tools/custom/{key}", s.pgUpdateCustomTool)
	mux.HandleFunc("DELETE /api/tools/custom/{key}", s.pgDeleteCustomTool)
	mux.HandleFunc("POST /api/settings/python/detect", s.pgDetectPython)
	mux.HandleFunc("POST /api/tools/{key}/reset", s.pgResetTool)
	// MCP CRUD
	mux.HandleFunc("GET /api/mcp", s.pgListMCP)
	mux.HandleFunc("GET /api/mcp/presets", s.pgListMCPPresets) // 表单模板，不落库
	mux.HandleFunc("POST /api/mcp", s.pgSaveMCP)
	mux.HandleFunc("DELETE /api/mcp/{id}", s.pgDeleteMCP)
	mux.HandleFunc("GET /api/mcp/{id}/tools", s.pgMCPTools)
	mux.HandleFunc("POST /api/mcp/{id}/refresh", s.pgRefreshMCP)
	// FOFA 连接测试（issue 式易用性：MCP 抽屉 FOFA 卡一键探测主号/备用 key）。
	mux.HandleFunc("POST /api/mcp/fofa/test", s.testFOFAConfig)
	// 资产同步 — ScopeSentry 数据源
	mux.HandleFunc("GET /api/sync/scopesentry/status", s.syncSSStatus)
	mux.HandleFunc("POST /api/sync/scopesentry/datasource", s.syncSSDatasource)
	mux.HandleFunc("GET /api/sync/scopesentry/projects", s.syncSSProjects)
	mux.HandleFunc("GET /api/sync/scopesentry/tasks", s.syncSSTasks)
	mux.HandleFunc("POST /api/sync/scopesentry/sync", s.syncSSRun)
	// Skill CRUD (文件系统)
	mux.HandleFunc("GET /api/skills", s.fsListSkills)
	mux.HandleFunc("POST /api/skills", s.fsCreateSkill)
	mux.HandleFunc("POST /api/skills/upload", s.fsUploadSkill)
	mux.HandleFunc("DELETE /api/skills/{name}", s.fsDeleteSkill)
	mux.HandleFunc("GET /api/skills/missing", s.fsMissingSkills)   // 未命中(想调但不存在)的 skill 名
	mux.HandleFunc("GET /api/skills/{name}/usage", s.fsSkillUsage) // 单个 skill 的最近调用
	mux.HandleFunc("PUT /api/skills/{name}/meta", s.fsUpdateSkillMeta)
	mux.HandleFunc("POST /api/skills/{name}/dirs", s.fsCreateDir)
	mux.HandleFunc("GET /api/skills/{name}/files", s.fsListFiles)
	// {file...} captures path segments including slashes (e.g. scripts/extract.py)
	mux.HandleFunc("GET /api/skills/{name}/files/{file...}", s.fsReadFile)
	mux.HandleFunc("PUT /api/skills/{name}/files/{file...}", s.fsWriteFile)
	mux.HandleFunc("DELETE /api/skills/{name}/files/{file...}", s.fsDeletePath)
	// MCP 资源侧可见性（更具体的 skill 路由会优先匹配）
	mux.HandleFunc("GET /api/visibility/{kind}/{id}", s.pgResourceVisibility)
	mux.HandleFunc("POST /api/visibility/toggle", s.pgToggleVisibility)
	// Skill 可见性（按名称，更具体，优先于上面的通配路由）
	mux.HandleFunc("GET /api/visibility/skill/{name}", s.pgSkillVisibility)
	mux.HandleFunc("POST /api/visibility/skill/toggle", s.pgToggleSkillVisibility)
	// LLM 多 profile
	mux.HandleFunc("GET /api/llm/presets", s.llmPresets)       // 厂商预设清单（只读）
	mux.HandleFunc("GET /api/llm/model-meta", s.llmModelMeta)   // 模型元数据推断
	mux.HandleFunc("POST /api/llm/url-hint", s.llmURLHint)      // base_url 归一提示
	mux.HandleFunc("POST /api/llm/probe", s.llmProbe)           // 端点探测
	mux.HandleFunc("POST /api/llm/check", s.llmCheck)           // 配置可用性检查
	mux.HandleFunc("GET /api/llm/profiles", s.pgListProfiles)
	mux.HandleFunc("POST /api/llm/profiles", s.pgSaveProfile)
	mux.HandleFunc("DELETE /api/llm/profiles/{id}", s.pgDeleteProfile)
	mux.HandleFunc("POST /api/llm/profiles/active", s.pgActivateProfile)
	mux.HandleFunc("GET /api/llm/retry-policy", s.pgGetLLMRetryPolicy)
	mux.HandleFunc("POST /api/llm/retry-policy", s.pgSaveLLMRetryPolicy)
	mux.HandleFunc("GET /api/llm/pool", s.pgLLMPoolStatus)
	mux.HandleFunc("POST /api/llm/pool/reset", s.pgLLMPoolReset)
	mux.HandleFunc("POST /api/llm/models", s.pgListModels)
	// LLM 额度卡片（上游 v0.4.124–126）：只读展示，查询失败不影响模型路由。
	mux.HandleFunc("GET /api/llm/quotas", s.listLLMQuotas)
	mux.HandleFunc("POST /api/llm/quotas/refresh", s.refreshAllLLMQuotas)
	mux.HandleFunc("POST /api/llm/profiles/{id}/quota", s.saveLLMQuota)
	mux.HandleFunc("POST /api/llm/profiles/{id}/quota/refresh", s.refreshLLMQuotaHandler)

	// 拦截规则管理
	mux.HandleFunc("GET /api/intercept/rules", s.interceptListRules)
	mux.HandleFunc("POST /api/intercept/rules", s.interceptCreateRule)
	mux.HandleFunc("PUT /api/intercept/rules/{id}", s.interceptUpdateRule)
	mux.HandleFunc("DELETE /api/intercept/rules/{id}", s.interceptDeleteRule)
	mux.HandleFunc("POST /api/intercept/rules/{id}/toggle", s.interceptToggleRule)

	// 资产拦截规则管理（全局黑名单：域名/IP/URL/CIDR）
	mux.HandleFunc("GET /api/asset-intercept/rules", s.assetInterceptListRules)
	mux.HandleFunc("POST /api/asset-intercept/rules", s.assetInterceptCreateRule)
	mux.HandleFunc("PUT /api/asset-intercept/rules/{id}", s.assetInterceptUpdateRule)
	mux.HandleFunc("DELETE /api/asset-intercept/rules/{id}", s.assetInterceptDeleteRule)
	mux.HandleFunc("POST /api/asset-intercept/rules/{id}/toggle", s.assetInterceptToggleRule)

	mux.HandleFunc("GET /api/intercept/pending", s.interceptListPending)
	mux.HandleFunc("GET /api/intercept/pending/{id}", s.interceptGetOne)
	mux.HandleFunc("POST /api/intercept/pending/{id}/decide", s.interceptDecide)
	mux.HandleFunc("GET /api/intercept/history", s.interceptHistory)
	mux.HandleFunc("GET /api/intercept/history/{id}", s.interceptDetail)
	mux.HandleFunc("GET /api/intercept/history/{id}/execution", s.interceptExecution)
	mux.HandleFunc("GET /api/intercept/task/{taskID}", s.interceptListTaskItems)
	mux.HandleFunc("GET /api/intercept/tool-config", s.interceptGetToolConfig)
	mux.HandleFunc("PUT /api/intercept/tool-config", s.interceptSetToolConfig)
	mux.HandleFunc("GET /api/intercept/judge", s.interceptGetJudgeConfig)
	mux.HandleFunc("PUT /api/intercept/judge", s.interceptSetJudgeConfig)
	mux.HandleFunc("GET /api/intercept/judge/usage", s.interceptJudgeUsage) // 兜底审批累计 token 用量

	// /api/* goes through CORS + JWT; everything else is served by the embedded
	// frontend (public — auth is enforced client-side and on the API). With the
	// no-embed build the webui handler just 404s (run `next dev` separately).
	// telemetry 中间件默认纯透传（只做一次原子读）；启用后为 /api 请求产生 span，
	// 只记方法/归一化路由/状态码，不记录查询串、请求正文或头。
	api := accessLog(securityHeaders(limitRequestBody(telemetry.Middleware(s.requireAuth(mux)))))
	root := http.NewServeMux()
	root.Handle("/api/", api)
	root.Handle("/", s.webuiHandler())
	// 静态页面同样需要 CSP/HSTS/XFO：只包 /api 的话 HTML 响应没有安全头。
	// API 会经过内层同名中间件，重复设置相同值无副作用。
	// adminGuard 在外壳层完成 Host/前缀判定，产生的 400/404 同样带安全头。
	return securityHeaders(s.adminGuard(root))
}

// --- handlers ---

// health 是**未鉴权**探活端点， deliberately 不携带任何身份信息——
// 公网部署时 service 名与精确版本号是最容易被测绘引擎（FOFA/shodan 类）
// 当作 body 指纹的内容。版本查询走鉴权的 /api/version。
func (s *Server) health(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, 200, map[string]any{"ok": true, "status": "ok"})
}

// version 是鉴权的版本查询（更新卡轮询换装完成用）。
func (s *Server) version(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, 200, map[string]any{"service": "kaiyang", "version": BuildVersion})
}

func (s *Server) stats(w http.ResponseWriter, r *http.Request) {
	out := map[string]any{}
	out["engine_mode"] = "idle"              // spec enum; overridden below when a task is active
	out["llm_configured"] = s.engine.Ready() // is an LLM provider installed at all
	if tr := s.m.Traffic(); tr != nil {
		c, _ := tr.Count()
		out["traffic"] = c
		out["traffic_enabled"] = true
	}
	if counts, err := s.m.Assets().CountsByType(); err == nil {
		total := 0
		for _, n := range counts {
			total += n
		}
		out["assets"] = total
		out["asset_counts"] = counts
	}

	// resolve the task: explicit ?task=<id> binds to that task (so a detail view
	// never silently follows a globally-changed active task); empty = active.
	taskParam := r.URL.Query().Get("task")
	t := s.m.ResolveTask(taskParam)
	if t == nil {
		if taskParam != "" && taskParam != "active" {
			writeErr(w, 404, "task not found")
			return
		}
		writeJSON(w, 200, out) // no task selected: only global fields
		return
	}
	out["llm_configured"] = s.engine.ReadyFor(t)

	st, _ := t.Store.Stats()
	out["exploration"] = st

	// per-task running state + heartbeat (distinct from "LLM configured").
	intents, _ := t.Store.ListByKind(db.KindIntent, 100000)
	inFlight := 0
	for _, in := range intents {
		if in.State == "running" {
			inFlight++
		}
	}
	goals, _ := t.Store.ListByKind(db.KindGoal, 10000)
	goalsMet := 0
	for _, g := range goals {
		if g.State == "met" {
			goalsMet++
		}
	}
	last := s.engine.LastActivity(t.ID)
	paused := s.engine.IsPaused(t.ID)
	activeCalls := s.engine.ActiveLLMCalls(t.ID)
	running := s.engine.ReadyFor(t) && s.engine.Started(t.ID) && !paused
	// A live event-driven engine with no work is healthy idle. Only a persisted
	// running intent without any corresponding LLM call can be considered stalled.
	stalled := running && activeCalls == 0 && inFlight > 0 && last > 0 && time.Now().Unix()-last > 120

	// engine_mode follows the spec enum (exploring|paused|stalled|idle).
	engineMode := "idle"
	switch {
	case paused:
		engineMode = "paused"
	case stalled:
		engineMode = "stalled"
	case running && activeCalls > 0:
		engineMode = "exploring"
	}
	out["engine_mode"] = engineMode

	out["active_task"] = map[string]any{
		"id": t.ID, "description": t.Description, "goal": t.Goal,
		"running":       running,
		"paused":        paused,
		"engine_mode":   engineMode,
		"in_flight":     inFlight,
		"llm_in_flight": activeCalls,
		"last_activity": last,
		"stalled":       stalled,
		"goals_total":   len(goals),
		"goals_met":     goalsMet,
	}
	writeJSON(w, 200, out)
}

func (s *Server) listTasks(w http.ResponseWriter, r *http.Request) {
	active := ""
	if t := s.m.ActiveTask(); t != nil {
		active = t.ID
	}
	list := s.m.List()
	metrics, _ := s.m.PG().TaskListMetricsAll()
	archiveBlockers, _ := s.m.PG().TaskArchiveBlockers()
	dtos := make([]TaskDTO, 0, len(list))
	for _, t := range list {
		dto := taskDTO(t, s.resolvedTaskStatus(t))
		applyTaskArchiveBlocker(&dto, archiveBlockers)
		metric := metrics[t.ExpID]
		dto.Tokens = tokenTotalDTO(metric.Tokens)
		// prefer the live in-memory heartbeat (fresher) and fall back to the
		// persisted max activity time (survives restarts) for run-duration display.
		dto.LastActivity = metric.LastActivity
		if live := s.engine.LastActivity(t.ID); live > dto.LastActivity {
			dto.LastActivity = live
		}
		dto.GoalsTotal = metric.Goals.Total
		dto.GoalsMet = metric.Goals.Met
		dto.InFlight = metric.RunningIntents
		dto.OpenIntents = metric.OpenIntents
		dto.Findings = FindingSeverityDTO{
			Critical: metric.Findings.Critical,
			High:     metric.Findings.High,
			Medium:   metric.Findings.Medium,
			Low:      metric.Findings.Low,
		}
		dtos = append(dtos, dto)
	}
	writeJSON(w, 200, map[string]any{"tasks": dtos, "active": active})
}

func (s *Server) resolvedTaskStatus(t *Task) string {
	if t == nil {
		return "created"
	}
	lifecycle := t.lifecycleSnapshot()
	switch {
	case isTerminalStatus(lifecycle.Status):
		return lifecycle.Status
	case lifecycle.Queued:
		return "queued"
	case lifecycle.Paused || s.engine.IsPaused(t.ID):
		return "paused"
	case t.llmStateSnapshot().FailoverState == "chain_exhausted" && s.engine.Started(t.ID):
		// LLM readiness is an execution dependency, not lifecycle state. Keeping
		// an exhausted task running lets the user edit/reset its chain directly.
		return "running"
	case s.engine.ReadyFor(t) && s.engine.Started(t.ID):
		return "running"
	default:
		return "created"
	}
}

func (s *Server) setActive(w http.ResponseWriter, r *http.Request) {
	var req struct {
		ID string `json:"id"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	if !s.m.SetActive(req.ID) {
		writeErr(w, 404, "task not found")
		return
	}
	// resume the engine for the opened task (idempotent — no-op if already running).
	// 排队中的任务:仅设为活跃可查看,不启动引擎(维持并发上限,由 reconcile 补位)。
	if t, ok := s.m.Task(req.ID); ok && !t.lifecycleSnapshot().Queued {
		s.engine.Run(s.ctx, t)
	}
	writeJSON(w, 200, map[string]any{"active": req.ID})
}

// taskAutopilot 开启/关闭单任务的「自主推进」。
//
// enabled=true + resume=true 就是「一键推进」：暂停/排队中的任务会被立即恢复并唤醒
// planner；已经结束的任务拒绝（要先复跑意图或新增目标把它救活），避免界面暗示一个
// 已经收尾的任务还能被这个按钮续命。
func (s *Server) taskAutopilot(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	t, ok := s.m.Task(id)
	if !ok {
		writeErr(w, 404, "task not found")
		return
	}
	var req struct {
		Enabled *bool `json:"enabled"`
		Resume  bool  `json:"resume"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.Enabled == nil {
		writeErr(w, 400, "enabled 必填（true|false）")
		return
	}
	ls := t.lifecycleSnapshot()
	if *req.Enabled && req.Resume && isTerminalStatus(ls.Status) {
		writeErr(w, 409, "任务已结束，请先复跑意图或新增目标恢复后再开启自主推进")
		return
	}
	updated, err := s.m.SetTaskAutopilot(id, *req.Enabled)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	resumed := false
	status := ls.Status
	if updated != nil {
		status = updated.lifecycleSnapshot().Status
		if *req.Enabled {
			if cur := updated.lifecycleSnapshot(); req.Resume && (cur.Paused || cur.Queued) {
				if _, err := s.applyTaskControl(updated, "resume"); err != nil {
					writeErr(w, 409, err.Error())
					return
				}
				resumed = true
				status = updated.lifecycleSnapshot().Status
			}
			updated.Notify() // 唤醒 planner 立刻按自主推进模式规划
		}
	}
	writeJSON(w, 200, map[string]any{
		"ok": true, "autopilot": *req.Enabled, "resumed": resumed, "status": status,
	})
}

// control pauses/resumes a task's autonomous execution (planner + workers).
func (s *Server) control(w http.ResponseWriter, r *http.Request) {
	t, ok := s.m.Task(r.PathValue("id"))
	if !ok {
		writeErr(w, 404, "task not found")
		return
	}
	var req struct {
		Action string `json:"action"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	if req.Action != "pause" && req.Action != "resume" {
		writeErr(w, 400, "action must be pause|resume")
		return
	}
	result, err := s.applyTaskControl(t, req.Action)
	if err != nil {
		writeErr(w, 409, err.Error())
		return
	}
	// 用户手动控制会接管节奏：取消平台排定的自动恢复并重置退避级别。
	s.cancelEgressResume(t.ID)
	writeJSON(w, 200, result)
}

// taskAutopilotEvents 返回任务自主推进的事件时间线（v0.4.68 数据已有、此前无路由无页面）。
func (s *Server) taskAutopilotEvents(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if _, ok := s.m.Task(id); !ok {
		writeErr(w, 404, "task not found")
		return
	}
	if s.m.pg == nil {
		writeJSON(w, 200, []any{})
		return
	}
	events, err := s.m.pg.ListAutopilotEvents(id, 200)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, events)
}

// controlIntent pauses, resumes, or cancels one local worker intent. A running
// worker is always stopped before state mutation/cleanup, preventing tool output
// that arrives after the user action from recreating deleted blackboard records.
func (s *Server) controlIntent(w http.ResponseWriter, r *http.Request) {
	t, ok := s.m.Task(r.PathValue("id"))
	if !ok {
		writeErr(w, 404, "task not found")
		return
	}
	if !s.engine.beginTaskOperation(t.ID) {
		writeErr(w, 409, "任务正在删除，无法控制意图")
		return
	}
	defer s.engine.decInflight(t.ID)

	iid, err := strconv.ParseInt(r.PathValue("iid"), 10, 64)
	if err != nil || iid <= 0 {
		writeErr(w, 400, "bad intent id")
		return
	}
	var req struct {
		Action string `json:"action"`
		Reason string `json:"reason"` // cancel(删除)时必填:删除原因
		Mode   string `json:"mode"`   // cancel 专用:soft(默认,假删除)| hard(真删除,级联移除独占子孙)
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, 400, "bad json: "+err.Error())
		return
	}
	if req.Action != "pause" && req.Action != "resume" && req.Action != "cancel" {
		writeErr(w, 400, "action must be pause|resume|cancel")
		return
	}

	result, err := s.applyIntentControl(r.Context(), t, iid, req.Action, req.Reason, req.Mode)
	if err != nil {
		writeErr(w, 409, err.Error())
		return
	}
	writeJSON(w, 200, result)
}

// rerunIntent 重跑一条没跑成功的意图(blocked/exhausted/stopped):把它置回 open,worker
// 会重新认领、从头再跑(已写回图谱的 fact/finding/asset 保留);若任务已终态/暂停则顺带复活。
// 用于「出错的 work 点击继续运行」——网络/LLM 抖动导致 blocked 后可一键重试。
func restoreRerunIntent(t *Task, before *db.Node) error {
	if t == nil || before == nil {
		return fmt.Errorf("missing intent rollback snapshot")
	}
	if before.State == "blocked" && before.BlockedReason != "" {
		return t.Store.SetIntentBlockedReason(before.ID, before.BlockedReason)
	}
	return t.Store.SetIntentState(before.ID, before.State)
}

func (s *Server) rerunIntent(w http.ResponseWriter, r *http.Request) {
	t, ok := s.m.Task(r.PathValue("id"))
	if !ok {
		writeErr(w, 404, "task not found")
		return
	}
	iid, err := strconv.ParseInt(r.PathValue("iid"), 10, 64)
	if err != nil {
		writeErr(w, 400, "bad intent id")
		return
	}
	if !s.engine.beginTaskOperation(t.ID) {
		writeErr(w, 409, "任务正在删除，无法重跑意图")
		return
	}
	defer s.engine.decInflight(t.ID)
	before, err := t.Store.GetNode(iid)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	reopened, err := t.Store.ReopenIntent(iid)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	if !reopened {
		writeErr(w, 409, "该意图不是可重跑状态(仅 blocked/exhausted/stopped 可重跑)")
		return
	}
	queued, err := s.admitTask(t, "resume")
	if err != nil {
		if rollbackErr := restoreRerunIntent(t, before); rollbackErr != nil {
			err = fmt.Errorf("%w; restore intent %d after admission failure: %v", err, iid, rollbackErr)
		}
		writeErr(w, 500, err.Error())
		return
	}
	log.Printf("[task] #%s 意图 #%d 已重开(重跑)", t.ID, iid)
	writeJSON(w, 200, map[string]any{"id": t.ID, "reopened": iid, "queued": queued})
}

// rerunBlocked 批量重跑本任务全部 blocked 意图(适合一次网络/LLM 断连导致多条 blocked 后
// 一键全部重试),置回 open 并复活任务;返回重开的条数。
func (s *Server) rerunBlocked(w http.ResponseWriter, r *http.Request) {
	t, ok := s.m.Task(r.PathValue("id"))
	if !ok {
		writeErr(w, 404, "task not found")
		return
	}
	if !s.engine.beginTaskOperation(t.ID) {
		writeErr(w, 409, "任务正在删除，无法重跑意图")
		return
	}
	defer s.engine.decInflight(t.ID)
	intents, err := t.Store.ListByKind(db.KindIntent, 1000000)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	before := make([]*db.Node, 0)
	for _, intent := range intents {
		if intent.State == "blocked" {
			copy := *intent
			before = append(before, &copy)
		}
	}
	n, err := t.Store.ReopenBlockedIntents()
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	queued := false
	if n > 0 {
		queued, err = s.admitTask(t, "resume")
		if err != nil {
			rollbackErrors := make([]string, 0)
			for _, intent := range before {
				if rollbackErr := restoreRerunIntent(t, intent); rollbackErr != nil {
					rollbackErrors = append(rollbackErrors, fmt.Sprintf("intent %d: %v", intent.ID, rollbackErr))
				}
			}
			if len(rollbackErrors) > 0 {
				err = fmt.Errorf("%w; restore blocked intents after admission failure: %s", err, strings.Join(rollbackErrors, "; "))
			}
			writeErr(w, 500, err.Error())
			return
		}
		log.Printf("[task] #%s 批量重开 %d 条 blocked 意图", t.ID, n)
	}
	writeJSON(w, 200, map[string]any{"id": t.ID, "reopened": n, "queued": queued})
}

// getLLM returns the current LLM config (key never exposed).
func (s *Server) getLLM(w http.ResponseWriter, r *http.Request) {
	s.cfgMu.Lock()
	defer s.cfgMu.Unlock()
	writeJSON(w, 200, map[string]any{
		"configured":       s.llmOn,
		"provider":         s.llmCfg.Provider(),
		"model":            s.llmCfg.Model,
		"base_url":         s.llmCfg.BaseURL,
		"proxy":            s.llmCfg.Proxy,
		"key_set":          s.llmCfg.APIKey != "",
		"rate_per_second":  s.llmCfg.RatePerSecond,
		"rate_per_minute":  s.llmCfg.RatePerMinute,
		"context_window_k": s.llmCfg.ContextWindowK,
		"thinking_type":    s.llmCfg.ThinkingType,
		"reasoning_effort": s.llmCfg.ReasoningEffort,
	})
}

// setLLM configures the LLM at runtime. A blank api_key keeps the existing key.
func (s *Server) setLLM(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Provider        string  `json:"provider"`
		Model           string  `json:"model"`
		BaseURL         string  `json:"base_url"`
		Proxy           string  `json:"proxy"`
		APIKey          string  `json:"api_key"`
		RatePerSecond   float64 `json:"rate_per_second"`
		RatePerMinute   float64 `json:"rate_per_minute"`
		ContextWindowK  int     `json:"context_window_k"`
		ThinkingType    string  `json:"thinking_type"`
		ReasoningEffort string  `json:"reasoning_effort"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	cfg := agent.ConfigFrom(req.Provider, req.Model, req.BaseURL, req.APIKey, req.Proxy)
	cfg.RatePerSecond, cfg.RatePerMinute = req.RatePerSecond, req.RatePerMinute
	cfg.ThinkingType = req.ThinkingType
	cfg.ReasoningEffort = req.ReasoningEffort
	if k := req.ContextWindowK; k > 0 { // 0 = keep default (200K); cap at 1M
		if k > 1000 {
			k = 1000
		}
		cfg.ContextWindowK = k
	}
	if cfg.APIKey == "" {
		s.cfgMu.Lock()
		cfg.APIKey = s.llmCfg.APIKey // keep existing key if not re-entered
		s.cfgMu.Unlock()
	}
	if cfg.APIKey == "" {
		writeErr(w, 400, "api_key required")
		return
	}
	// Validate provider construction before persisting it as the active profile.
	if _, err := cfg.NewProvider(); err != nil {
		writeErr(w, 400, "provider init failed: "+err.Error())
		return
	}
	if err := s.saveLLMConfig(cfg); err != nil {
		writeErr(w, 500, "persist provider failed: "+err.Error())
		return
	}
	s.invalidateProfileAgents()
	if _, ok := s.loadLLMConfig(); !ok {
		writeErr(w, 500, "saved provider is unavailable")
		return
	}
	if err := s.applyLLM(cfg); err != nil {
		writeErr(w, 400, "provider init failed: "+err.Error())
		return
	}
	log.Printf("[engine] LLM configured via UI: %s / %s", cfg.Provider(), cfg.Model)
	s.getLLM(w, r)
}

// testLLM makes a real minimal completion to verify the config works.
func (s *Server) testLLM(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Provider         string `json:"provider"`
		Model            string `json:"model"`
		BaseURL          string `json:"base_url"`
		Proxy            string `json:"proxy"`
		APIKey           string `json:"api_key"`
		ThinkingType     string `json:"thinking_type"`
		ReasoningEffort  string `json:"reasoning_effort"`
		ProfileID        *int64 `json:"profile_id"`         // 测已存 profile 时传入：api_key 为空则用它存的 key
		Streaming        *bool  `json:"streaming"`          // 省略=流式，与保存 profile 时同一套默认
		SessionHeaderKey string `json:"session_header_key"` // 非空=测试时也带该自定义会话头，值为一次性随机 session id
		StripHistoryThinking bool `json:"strip_history_thinking"` // 测试请求同样剥离历史 thinking，与真实运行一致
		UserAgent        string `json:"user_agent"`         // 非空=测试请求也用这个 UA；空=该 profile 存的值/默认
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	cfg := agent.ConfigFrom(req.Provider, req.Model, req.BaseURL, req.APIKey, req.Proxy)
	// mirror production: send the SAME thinking params so a provider that rejects the
	// reasoning_effort/thinking field fails the test too (no false "test ok, run 400").
	cfg.ThinkingType = req.ThinkingType
	cfg.ReasoningEffort = req.ReasoningEffort
	// 同理，收发模式也照该 profile 的选择来：只支持其中一种通道的端点必须在这里就
	// 暴露，而不是等会话里才发现"测试通过的配置根本跑不动"。
	if req.Streaming != nil {
		cfg.Stream = *req.Streaming
	}
	// 自定义会话头名照该配置来：非空则测试请求也发这个头(值为一次性随机 session id，
	// 见 TestConnection)。opencode zen 等强制要求 x-opencode-session 的端点，缺了它
	// 直接 400，必须在测试路径上也带上，否则"对话通、测试 400"。
	cfg.SessionHeaderKey = req.SessionHeaderKey
	// 历史 thinking 剥离同样在测试路径上生效：测试必须与真实运行的请求形态一致。
	cfg.StripHistoryThinking = req.StripHistoryThinking
	// User-Agent 也照该配置来：测试请求必须和真实运行完全一致，否则会出现
	// 「测试通过、跑任务 403」——被 WAF 拦默认 UA 的场景正是本字段要解决的。
	cfg.UserAgent = req.UserAgent
	// API Key 解析优先级：表单输入 > 指定 profile 存的 key > 全局配置的 key。
	// 已存 profile 的 key 不回传浏览器，所以测试已存配置时表单为空，需从 DB 取。
	// 会话头名/UA 同理：表单未带时用已存 profile 的值兜底。
	if req.ProfileID != nil && (cfg.APIKey == "" || cfg.SessionHeaderKey == "" || cfg.UserAgent == "") {
		if p, err := s.m.pg.ProfileByID(*req.ProfileID); err == nil && p != nil {
			if cfg.APIKey == "" {
				cfg.APIKey = p.APIKey
			}
			if cfg.SessionHeaderKey == "" {
				cfg.SessionHeaderKey = p.SessionHeaderKey
			}
			if cfg.UserAgent == "" {
				cfg.UserAgent = p.UserAgent
			}
		}
	}
	if cfg.APIKey == "" {
		s.cfgMu.Lock()
		cfg.APIKey = s.llmCfg.APIKey
		s.cfgMu.Unlock()
	}
	if cfg.APIKey == "" {
		writeJSON(w, 200, map[string]any{"ok": false, "error": "未提供 API Key"})
		return
	}
	// 重试参数【不】带进连接测试:测试有 30s 硬超时,把配置的重试次数/长间隔叠上去
	// 只会让一个本来能用的端点测成"超时失败"。测试看的是"这个端点通不通",重试节奏
	// 是跑起来之后的事。
	lat, reply, err := agent.TestConnection(r.Context(), cfg)
	if err != nil {
		writeJSON(w, 200, map[string]any{"ok": false, "error": err.Error()})
		return
	}
	// 回传模型实际回复，让"测试通过"有据可查：看得见它确实说了话，而不只是 HTTP 200。
	writeJSON(w, 200, map[string]any{
		"ok": true, "latency_ms": lat.Milliseconds(), "model": cfg.Model, "reply": truncateReply(reply),
	})
}

// truncateReply clips a connection-test reply for display. A model told to answer
// "OK" can still ramble (or think out loud); the UI only needs enough to show it
// really said something. Rune-based so multibyte text never splits mid-character.
func truncateReply(s string) string {
	const max = 200
	r := []rune(s)
	if len(r) <= max {
		return s
	}
	return string(r[:max]) + "…"
}

// maxTaskTextLen 限制任务描述/目标的长度。两者都会进入 planner/worker 的提示前缀，
// 任务列表接口也原样返回；没有上限时 1 MiB 的描述能直接入库（本地靶场实测
// POST /api/tasks 返回 201，随后每一轮都按这个长度烧 token）。
const maxTaskTextLen = 64 << 10

// validateTaskText 校验描述/目标长度，字段名用于错误文案。
func validateTaskText(field, v string) error {
	if len(v) > maxTaskTextLen {
		return fmt.Errorf("%s 过长（最多 %d 字节）", field, maxTaskTextLen)
	}
	return nil
}

type createTaskReq struct {
	Name                 string   `json:"name,omitempty"` // 可选任务名称;省略/空=未命名
	CategoryID           *int64   `json:"category_id,omitempty"`
	Description          string   `json:"description"`
	Goal                 string   `json:"goal"`
	LLMProfileID         *int64   `json:"llm_profile_id,omitempty"`    // 指定运行本任务的 LLM 配置;省略/null=用激活配置
	LLMProfileIDs        []int64  `json:"llm_profile_ids,omitempty"`   // 有序任务级配置链;第一项初始生效
	SourceTaskIDs        []string `json:"source_task_ids,omitempty"`   // 仅直接、只读继承的来源任务
	CompanyIDs           []int64  `json:"company_ids,omitempty"`       // 关联企业范围并快照关联当前企业资产;不复制资产或强制生成意图
	TimeoutSeconds       int      `json:"timeout_seconds"`             // 任务级超时(秒);0/省略=不限时
	PlanHeartbeatSeconds int      `json:"plan_heartbeat_seconds"`      // planner 心跳触发间隔(秒);0/省略=默认600(10min);下限=默认=600,低于自动抬到600
	SeedFirstIntent      *bool    `json:"seed_first_intent,omitempty"` // 创建时直接下发一条种子意图(内容=描述+目标),让 worker 免等首轮 planner 直接开跑;省略/null=默认关闭,走标准先规划再执行。显式传 true 才开(CTF 常一 work 解决时可省掉开跑前的 planner 轮)。
	CoverageEnabled      *bool    `json:"coverage_enabled,omitempty"`  // 资产覆盖度功能;省略/null=默认开(true)。false=关闭覆盖度计算/展示/自动累积范围+隐藏 add_task_scope/list_untested_assets。company 关联不受影响。
	// InterceptRules 任务级资产拦截/允许规则(创建时录入,存 task_intercept_rules,不进全局表)。
	InterceptRules []taskInterceptRuleReq `json:"intercept_rules,omitempty"`
	// AuthConfig 任务级目标登录凭据（v0.4.8）：worker 先登录再测；创建后可用
	// POST /api/tasks/{id}/auth-check 做一次登录自检。密码/TOTP 只进 DB。
	AuthConfig *db.TaskAuthConfig `json:"auth_config,omitempty"`

	// KAIYANG 审核 / 场景模板
	ReviewEnabled     *bool  `json:"review_enabled,omitempty"`
	ReviewAuto        *bool  `json:"review_auto,omitempty"`
	WorkerCount       int    `json:"worker_count,omitempty"`
	AssetMode         string `json:"asset_mode,omitempty"`
	PreAgent          string `json:"pre_agent,omitempty"`
	PlannerTemplateID *int64 `json:"planner_template_id,omitempty"`
	WorkerTemplateID  *int64 `json:"worker_template_id,omitempty"`
	PlannerPrompt     string `json:"planner_prompt,omitempty"`
	WorkerPrompt      string `json:"worker_prompt,omitempty"`
}

func (s *Server) createTask(w http.ResponseWriter, r *http.Request) {
	var req createTaskReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, 400, "bad json: "+err.Error())
		return
	}
	if err := validateTaskText("description", req.Description); err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	if err := validateTaskText("goal", req.Goal); err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	if strings.TrimSpace(req.Description) == "" {
		req.Description = "未命名任务"
	}
	if len(req.LLMProfileIDs) == 0 && req.LLMProfileID != nil {
		req.LLMProfileIDs = []int64{*req.LLMProfileID}
	}
	if err := s.validateTaskProfileIDs(req.LLMProfileIDs); err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	if req.TimeoutSeconds < 0 {
		req.TimeoutSeconds = 0
	}
	if len(req.SourceTaskIDs) > db.MaxTaskSourceCount {
		writeErr(w, 400, fmt.Sprintf("关联任务最多选择 %d 个", db.MaxTaskSourceCount))
		return
	}
	sourceIDs := make([]int64, 0, len(req.SourceTaskIDs))
	seenSources := map[int64]bool{}
	for _, raw := range req.SourceTaskIDs {
		id, err := strconv.ParseInt(strings.TrimSpace(raw), 10, 64)
		if err != nil || id <= 0 || seenSources[id] {
			writeErr(w, 400, "关联任务 id 无效或重复")
			return
		}
		if _, ok := s.m.Task(strconv.FormatInt(id, 10)); !ok {
			writeErr(w, 400, fmt.Sprintf("关联任务 #%d 不存在", id))
			return
		}
		seenSources[id] = true
		sourceIDs = append(sourceIDs, id)
	}
	companyIDs, err := db.NormalizeTaskCompanyIDs(req.CompanyIDs)
	if err != nil {
		writeErr(w, 400, fmt.Sprintf("关联企业无效：最多选择 %d 个有效企业", db.MaxTaskCompanyCount))
		return
	}
	req.CompanyIDs = companyIDs
	interceptRules, err := buildTaskInterceptRules(req.InterceptRules)
	if err != nil {
		writeErr(w, 400, "任务级拦截规则无效："+err.Error())
		return
	}
	if req.AuthConfig != nil {
		if err := req.AuthConfig.Normalize(); err != nil {
			writeErr(w, 400, "登录配置无效："+err.Error())
			return
		}
	}
	reviewEnabled := false
	if req.ReviewEnabled != nil {
		reviewEnabled = *req.ReviewEnabled
	}
	reviewAuto := false
	if req.ReviewAuto != nil {
		reviewAuto = *req.ReviewAuto
	}
	// 分类即场景预设：未显式传审核/模板时，按分类默认值带出。
	var categoryPreset *db.TaskCategoryPreset
	if req.CategoryID != nil {
		categoryPreset, _ = s.m.pg.GetTaskCategoryPreset(*req.CategoryID)
	}
	if req.ReviewEnabled == nil && categoryPreset != nil {
		reviewEnabled = categoryPreset.ReviewEnabled
	}
	if req.PlannerTemplateID == nil && categoryPreset != nil && categoryPreset.PlannerTemplateID > 0 {
		id := categoryPreset.PlannerTemplateID
		req.PlannerTemplateID = &id
	}
	if req.WorkerTemplateID == nil && categoryPreset != nil && categoryPreset.WorkerTemplateID > 0 {
		id := categoryPreset.WorkerTemplateID
		req.WorkerTemplateID = &id
	}
	if strings.TrimSpace(req.AssetMode) == "" && categoryPreset != nil && categoryPreset.AssetMode != "" {
		req.AssetMode = categoryPreset.AssetMode
	}
	plannerPrompt := strings.TrimSpace(req.PlannerPrompt)
	if plannerPrompt == "" && req.PlannerTemplateID != nil && *req.PlannerTemplateID > 0 {
		if tpl, e := s.m.pg.GetPromptTemplate("planner", *req.PlannerTemplateID); e == nil {
			plannerPrompt = tpl.Body
		}
	}
	workerPrompt := strings.TrimSpace(req.WorkerPrompt)
	if workerPrompt == "" && req.WorkerTemplateID != nil && *req.WorkerTemplateID > 0 {
		if tpl, e := s.m.pg.GetPromptTemplate("worker", *req.WorkerTemplateID); e == nil {
			workerPrompt = tpl.Body
		}
	}
	workerCount := req.WorkerCount
	if workerCount < 0 {
		workerCount = 0
	}
	if workerCount > 16 {
		workerCount = 16
	}
	assetMode := strings.TrimSpace(req.AssetMode)
	if assetMode == "" {
		assetMode = "pentest"
	}
	t, err := s.m.CreateTaskWithOptions(req.Description, req.Goal, db.TaskCreateOptions{
		Name: strings.TrimSpace(req.Name), CategoryID: req.CategoryID,
		SourceTaskIDs: sourceIDs, CompanyIDs: req.CompanyIDs, LLMProfileIDs: req.LLMProfileIDs,
		TimeoutSeconds: req.TimeoutSeconds, PlanHeartbeatSeconds: req.PlanHeartbeatSeconds,
		CoverageEnabled: req.CoverageEnabled,
		InterceptRules:  interceptRules,
		AuthConfig:      req.AuthConfig,
		ReviewEnabled:   reviewEnabled, ReviewAuto: reviewAuto,
		PlannerPromptOverride: plannerPrompt, WorkerPromptOverride: workerPrompt,
		WorkerCount: workerCount, AssetMode: assetMode, PreAgent: strings.TrimSpace(req.PreAgent),
		CreatedBy: auditActor(r),
	})
	if err != nil {
		if errors.Is(err, db.ErrTaskCategoryInvalid) || errors.Is(err, db.ErrTaskCategoryNotFound) {
			writeErr(w, 400, "任务分类不存在或无效")
			return
		}
		if errors.Is(err, db.ErrTaskCompanyIDsInvalid) || errors.Is(err, db.ErrTaskCompanyNotFound) {
			writeErr(w, 400, "关联企业不存在或无效")
			return
		}
		writeErr(w, 500, err.Error())
		return
	}
	log.Printf("[task] 新建任务 #%s «%s» 目标: %s", t.ID, req.Description, req.Goal)
	// 峰谷调度：高峰期创建的任务自动标记 peak_hold（等低谷再启动）。
	s.applyPeakHoldToNewTask(t.ID)
	// 自主推进默认值（issue #147）：跟随设置页 autopilot_default（默认关）。
	// 请求未显式指定时以设置为准，让「默认关/默认开」在这里真实生效。
	apc := autopilotConfigFromPG(s.m.pg)
	if apc.Default {
		if _, err := s.m.SetTaskAutopilot(t.ID, true); err != nil {
			log.Printf("[task] #%s 按设置开启自主推进失败: %v", t.ID, err)
		}
	}
	// 共享的建后流程(seed + 种子意图 + 后台目标分解 + engine.Run),与 spawn_task 复用同一段。
	// launchTask 内部异步,不阻塞 UI —— 目标分解在后台可见地进行。
	s.launchTask(t, req.Description+" "+req.Goal, req.SeedFirstIntent != nil && *req.SeedFirstIntent)
	writeJSON(w, 201, taskDTO(t, s.resolvedTaskStatus(t)))
}

func (s *Server) validateTaskProfileIDs(ids []int64) error {
	seen := map[int64]bool{}
	for _, id := range ids {
		if id <= 0 || seen[id] {
			return fmt.Errorf("LLM 配置 id 无效或重复")
		}
		seen[id] = true
		if _, ok := s.loadProfileConfig(id); !ok {
			return fmt.Errorf("LLM 配置 #%d 不存在或未设置 API Key", id)
		}
	}
	return nil
}

func (s *Server) updateTaskLLMProfiles(w http.ResponseWriter, r *http.Request) {
	t, ok := s.m.Task(r.PathValue("id"))
	if !ok {
		writeErr(w, 404, "task not found")
		return
	}
	// 任何生命周期状态(含终态)都可以改链:任务结束后主 Agent 对话仍走这条链,
	// 模型不可用时不换链就等于把已完成任务的交互一起锁死。
	before := t.llmStateSnapshot()
	var req struct {
		LLMProfileIDs      []int64 `json:"llm_profile_ids"`
		ActiveLLMProfileID *int64  `json:"active_llm_profile_id"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, 400, "bad json: "+err.Error())
		return
	}
	if err := s.validateTaskProfileIDs(req.LLMProfileIDs); err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	active := int64(0)
	if req.ActiveLLMProfileID != nil {
		active = *req.ActiveLLMProfileID
	}
	reopened, err := s.m.ReplaceTaskLLMProfiles(t.ID, req.LLMProfileIDs, active)
	if err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	// Profile edits affect only subsequent LLM calls. Existing in-flight calls
	// retain their provider. Concurrency reconciliation treats ActiveLLMCalls as a
	// live slot and postpones an unavailable task's pause/queue transition until
	// the call returns; a nudge lets an idle running task resume promptly.
	t.Notify()
	go s.reconcileConcurrency()
	llmState := t.llmStateSnapshot()
	result := map[string]any{
		"id": t.ID, "llm_profile_ids": llmState.ProfileIDs,
		"active_llm_profile_id": llmState.ActiveID,
		"llm_failover_state":    llmState.FailoverState, "reopened_intents": reopened,
	}
	if !sameOptionalID(before.ActiveID, llmState.ActiveID) {
		event := s.emitManualTaskLLMSwitch(t, before.ActiveID, llmState.ActiveID)
		result["switch_event"] = activityDTO(event)
	}
	writeJSON(w, 200, result)
}

var (
	reURL    = regexp.MustCompile(`https?://[^\s'"]+`)
	reCIDR   = regexp.MustCompile(`\b(?:\d{1,3}\.){3}\d{1,3}/\d{1,2}\b`)
	reIPPort = regexp.MustCompile(`\b((?:\d{1,3}\.){3}\d{1,3})(?::(\d{1,5}))?`)
	reDomain = regexp.MustCompile(`\b((?:[a-zA-Z0-9-]+\.)+[a-zA-Z]{2,})(?::(\d{1,5}))?`)
)

// hostToken 把 URL 里取出的 host 截到第一个不属于主机名的字符。中文任务描述里常见
// 「https://host（说明）」这种全角括号紧贴域名、且括号内还有字母的写法；url.Parse
// 会把它整体当成 host，后续按该 host 建站点资产（内部版 v0.10.25 实测）。
func hostToken(h string) string {
	h = strings.ToLower(strings.TrimSpace(h))
	cut := len(h)
	for i, r := range h {
		if (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') || r == '.' || r == '-' || r == ':' {
			continue
		}
		cut = i
		break
	}
	// 只裁掉首尾的 "." / "-"；":" 属于 IPv6，不能在两端裁（否则 "::1" 会被削成 "1"）。
	return strings.Trim(h[:cut], ".-")
}

// parseTarget extracts a target (scheme, host, port) from free text, supporting
// full URLs, IP[:port] and domain[:port]. ok=false when nothing parseable.
func parseTarget(text string) (scheme, host string, port int, ok bool) {
	text = strings.TrimSpace(text)
	if m := reURL.FindString(text); m != "" {
		if u, err := url.Parse(m); err == nil && u.Hostname() != "" {
			scheme = strings.ToLower(u.Scheme)
			// 与内部版同口径：中文说明里的全角括号会黏在域名后面，不截断会拿
			// "host（说明" 去建站点资产（内部版 v0.10.25 实测）。
			host = hostToken(u.Hostname())
			if host == "" {
				return "", "", 0, false
			}
			port = portOr(u.Port(), defaultPort(scheme))
			return scheme, host, port, true
		}
	}
	if m := reIPPort.FindStringSubmatch(text); m != nil {
		host = m[1]
		port = portOr(m[2], 80)
		return schemeForPort(port), host, port, true
	}
	if m := reDomain.FindStringSubmatch(text); m != nil {
		host = strings.ToLower(m[1])
		if m[2] == "" {
			return "https", host, 443, true
		}
		port = portOr(m[2], 443)
		return schemeForPort(port), host, port, true
	}
	return "", "", 0, false
}

func portOr(s string, d int) int {
	if n, err := strconv.Atoi(s); err == nil && n > 0 {
		return n
	}
	return d
}
func defaultPort(scheme string) int {
	if scheme == "http" {
		return 80
	}
	return 443
}
func schemeForPort(p int) string {
	if p == 443 || p == 8443 {
		return "https"
	}
	return "http"
}

// llmHost returns the host of the configured LLM endpoint (to keep it out of scope).
func (s *Server) llmHost() string {
	s.cfgMu.Lock()
	base := s.llmCfg.BaseURL
	s.cfgMu.Unlock()
	if base == "" {
		return ""
	}
	if u, err := url.Parse(base); err == nil {
		return strings.ToLower(u.Hostname())
	}
	return ""
}

func (s *Server) seed(t *Task, text string) {
	scheme, host, port, ok := parseTarget(text)
	if !ok {
		log.Printf("[seed] task %s: 未能从 %q 解析出目标 host/IP，不创建站点（请手动配置 scope）", t.ID, text)
		return
	}
	// P0-1 guard: never treat the configured LLM gateway as a target.
	if gw := s.llmHost(); gw != "" && host == gw {
		log.Printf("[seed] task %s: 目标 %q 是 LLM 网关，拒绝作为渗透目标", t.ID, host)
		return
	}

	u := scheme + "://" + host
	if !(scheme == "https" && port == 443) && !(scheme == "http" && port == 80) {
		u += ":" + strconv.Itoa(port)
	}
	var rootID int64
	if as := s.m.Assets(); as != nil {
		taskID, _ := strconv.ParseInt(t.ID, 10, 64)
		if net.ParseIP(host) != nil {
			rootID, _ = as.UpsertIP(db.UpsertIPReq{IP: host, TaskID: taskID})
		} else if scheme == "https" || scheme == "http" {
			rootID, _ = as.UpsertHTTPService(db.UpsertHTTPServiceReq{URL: u, TaskID: taskID})
		} else {
			rootID, _ = as.UpsertRootDomain(db.UpsertRootDomainReq{Domain: host, TaskID: taskID})
		}
		if rootID > 0 {
			_ = as.SetTaskAssetSource(taskID, rootID, "task", "由任务描述或目标初始化", nil)
		}
	}
	// anchor the seeded assets to this task's begin root as lineage/provenance
	// (the asset graph is global and shared; anchoring no longer gates reads).
	if rootID > 0 {
		if begin, _ := t.Store.OriginFactID(); begin > 0 {
			_ = t.Store.Anchor(begin, rootID)
		}
	}
	log.Printf("[seed] task %s: 目标站点 %s", t.ID, u)
	// 不在这里 Notify:首轮是否触发统一由 engine.Run 的 HasActiveIntent 决定(种子意图任务
	// 跳过首轮)。seed 早于 Run 执行,若在此 Notify 会 buffered 到通道、被 plannerLoop 启动时
	// 消费掉而绕过 Run 的门控 → 种子任务仍误触发首轮。
}

// seedFirstIntent writes ONE open intent (summary = 描述+目标) into the task's
// frontier at creation, so a worker can claim and run it immediately without first
// waiting a planner round. Mirrors a planner top-level intent: it links from the
// origin fact (RelDerivedFrom) so it still traces back to a fact node. Best-effort —
// a failure just falls back to the normal planner-driven flow.
func (s *Server) seedFirstIntent(t *Task) {
	// pre_agent：种子意图不直接投给 worker，而是以 proposed + executor=<key> 落库，
	// 由自定义执行器阶段领取；默认 worker 的 Frontier 会跳过它。
	if key := strings.TrimSpace(t.PreAgent); key != "" {
		id, err := t.Store.AddNode("intent", map[string]any{
			"summary":  fmt.Sprintf("完成任务目标：%s", t.Goal),
			"executor": key,
		}, 8, "proposed", "seed", nil)
		if err != nil {
			log.Printf("[seed] task %s: 下发 pre_agent 种子失败: %v", t.ID, err)
			return
		}
		if origin, _ := t.Store.OriginFactID(); origin > 0 {
			_ = t.Store.Link(origin, db.RelDerivedFrom, id)
		}
		log.Printf("[seed] task %s: 已下发 pre_agent 种子意图 #%d（执行器 %s）", t.ID, id, key)
		return
	}
	// v0.4.46：种子意图只适用于简单任务——描述+目标合计 ≤200 字符时才下发。
	// 复杂任务（如渗透测试全流程描述动辄上千字）让 planner 拆解成 3-5 条具体
	// 意图，不生成「做整个任务」的种子——否则 worker 收到等于收到整个任务。
	combined := strings.TrimSpace(t.Goal + " " + t.Description)
	if len([]rune(combined)) > 200 {
		log.Printf("[seed] task %s: 描述+目标合计 %d 字符超过 200，跳过种子意图（由 planner 拆解）", t.ID, len([]rune(combined)))
		return
	}
	summary := fmt.Sprintf("完成任务目标：%s", t.Goal)
	id, err := t.Store.AddIntent(map[string]any{"summary": summary}, 8, nil, "seed")
	if err != nil {
		log.Printf("[seed] task %s: 下发种子意图失败: %v", t.ID, err)
		return
	}
	if origin, _ := t.Store.OriginFactID(); origin > 0 {
		_ = t.Store.Link(origin, db.RelDerivedFrom, id)
	}
	log.Printf("[seed] task %s: 已下发种子意图 #%d（短任务）", t.ID, id)
}

func (s *Server) getTask(w http.ResponseWriter, r *http.Request) {
	t, ok := s.m.Task(r.PathValue("id"))
	if !ok {
		writeErr(w, 404, "task not found")
		return
	}
	dto := taskDTO(t, s.resolvedTaskStatus(t))
	archiveBlockers, _ := s.m.PG().TaskArchiveBlockers()
	applyTaskArchiveBlocker(&dto, archiveBlockers)
	// 详情接口原来不填聚合字段（漏洞数/token/意图数/最近活动），与列表页对不上：
	// 列表里有 N 个漏洞，点进去详情全是 0。列表怎么算，这里就怎么算（同源同口径）。
	if m, ok, err := s.m.PG().TaskListMetrics(t.ExpID); err == nil && ok {
		dto.Tokens = tokenTotalDTO(m.Tokens)
		dto.LastActivity = m.LastActivity
		if live := s.engine.LastActivity(t.ID); live > dto.LastActivity {
			dto.LastActivity = live
		}
		dto.GoalsTotal = m.Goals.Total
		dto.GoalsMet = m.Goals.Met
		dto.InFlight = m.RunningIntents
		dto.OpenIntents = m.OpenIntents
		dto.Findings = FindingSeverityDTO{
			Critical: m.Findings.Critical,
			High:     m.Findings.High,
			Medium:   m.Findings.Medium,
			Low:      m.Findings.Low,
		}
	}
	writeJSON(w, 200, dto)
}

// taskCoverage returns a task's rough asset test coverage (denominator/tested/backlog).
func (s *Server) taskCoverage(w http.ResponseWriter, r *http.Request) {
	t, ok := s.m.Task(r.PathValue("id"))
	if !ok {
		writeErr(w, 404, "task not found")
		return
	}
	as := s.m.Assets()
	if as == nil {
		writeErr(w, 503, "asset store 未启用")
		return
	}
	// 资产覆盖度功能关闭 → 短路返回 {enabled:false}，前端据此隐藏覆盖度卡片/进度。
	if !t.CoverageEnabled {
		writeJSON(w, 200, &db.Coverage{Enabled: false, ByType: []db.CoverageByType{}})
		return
	}
	taskID, _ := strconv.ParseInt(t.ID, 10, 64)
	cov, err := as.TaskCoverageWithSources(taskID)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	cov.Enabled = true
	writeJSON(w, 200, cov)
}

// taskRetestCandidates 批量复测（v0.4.27）：返回本任务 status=pending 且无进行中
// 复测的漏洞清单（默认 critical/high，可用 severities 收窄/放开）+ 全部漏洞的
// 最新复测状态（前端据此标「已复测/未复测」）。纯读接口——真正发起复测仍走
// 单条 POST /findings/{id}/retests（并发由前端串行控制，一次只跑一个复测会话）。
func (s *Server) taskRetestCandidates(w http.ResponseWriter, r *http.Request) {
	t, ok := s.m.Task(r.PathValue("id"))
	if !ok {
		writeErr(w, 404, "task not found")
		return
	}
	taskID, _ := strconv.ParseInt(t.ID, 10, 64)
	severities := []string{"critical", "high"}
	if raw := strings.TrimSpace(r.URL.Query().Get("severities")); raw != "" {
		severities = nil
		for _, v := range strings.Split(raw, ",") {
			if v = strings.TrimSpace(v); db.ValidSeverity(v) {
				severities = append(severities, v)
			}
		}
	}
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	if limit <= 0 {
		limit = 100
	}
	if limit > 500 {
		limit = 500
	}
	candidates, err := s.m.pg.RetestCandidates(taskID, severities, limit)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	states, err := s.m.pg.RetestStatesByTask(taskID)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	stateList := make([]db.RetestState, 0, len(states))
	for _, st := range states {
		stateList = append(stateList, st)
	}
	writeJSON(w, 200, map[string]any{"candidates": candidates, "retest_states": stateList})
}

// taskCoverageGraph returns the force-directed asset coverage graph for a task:
// all in-scope assets (每种类型) + 连接用的根域名/公司节点, each carrying tested/in_scope.
func (s *Server) taskCoverageGraph(w http.ResponseWriter, r *http.Request) {
	t, ok := s.m.Task(r.PathValue("id"))
	if !ok {
		writeErr(w, 404, "task not found")
		return
	}
	as := s.m.Assets()
	if as == nil {
		writeErr(w, 503, "asset store 未启用")
		return
	}
	taskID, _ := strconv.ParseInt(t.ID, 10, 64)
	g, err := as.BuildCoverageGraph(taskID, t.ExpID)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, g)
}

// taskAssetRefs returns the intents / facts / findings in this task anchored to a
// given asset id — powers the coverage-graph node drawer's「关联意图 / 关联事实」。
func (s *Server) taskAssetRefs(w http.ResponseWriter, r *http.Request) {
	t, ok := s.m.Task(r.PathValue("id"))
	if !ok {
		writeErr(w, 404, "task not found")
		return
	}
	assetID, _ := strconv.ParseInt(r.URL.Query().Get("asset_id"), 10, 64)
	if assetID <= 0 {
		writeErr(w, 400, "需要 asset_id")
		return
	}
	refs, err := t.Store.AssetRefsWithSources(assetID)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	intents := []CoverageAssetRefDTO{}
	facts := []CoverageAssetRefDTO{}
	findings := []CoverageAssetRefDTO{}
	for _, ref := range refs {
		dto := coverageAssetRefDTO(ref)
		switch ref.Kind {
		case "intent":
			intents = append(intents, dto)
		case "fact":
			facts = append(facts, dto)
		case "finding":
			findings = append(findings, dto)
		}
	}
	writeJSON(w, 200, map[string]any{"intents": intents, "facts": facts, "findings": findings})
}

// taskScopeList returns a task's scope rows (coverage denominator sources).
func (s *Server) taskScopeList(w http.ResponseWriter, r *http.Request) {
	t, ok := s.m.Task(r.PathValue("id"))
	if !ok {
		writeErr(w, 404, "task not found")
		return
	}
	as := s.m.Assets()
	if as == nil {
		writeErr(w, 503, "asset store 未启用")
		return
	}
	taskID, _ := strconv.ParseInt(t.ID, 10, 64)
	rows, err := as.ListTaskScopeWithSources(taskID)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"scope": rows})
}

func (s *Server) taskScopeAdd(w http.ResponseWriter, r *http.Request) {
	t, ok := s.m.Task(r.PathValue("id"))
	if !ok {
		writeErr(w, 404, "task not found")
		return
	}
	as := s.m.Assets()
	if as == nil {
		writeErr(w, 503, "asset store 未启用")
		return
	}
	var body struct {
		Kind   string `json:"kind"`
		Value  string `json:"value"`
		Reason string `json:"reason"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
		writeErr(w, 400, "invalid JSON")
		return
	}
	taskID, _ := strconv.ParseInt(t.ID, 10, 64)
	ts, err := as.AddAgentScope(taskID, body.Kind, body.Value, body.Reason, "manual")
	if err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	writeJSON(w, 200, ts)
}

// taskScopeApprove / taskScopeReject 让运营者处理 agent 申请的范围（S1）。
// 只有 pending 行可以流转；已处理或不存在分别返回 409 / 404。
func (s *Server) taskScopeApprove(w http.ResponseWriter, r *http.Request) {
	s.taskScopeSetState(w, r, db.StateScopeApproved)
}

func (s *Server) taskScopeReject(w http.ResponseWriter, r *http.Request) {
	s.taskScopeSetState(w, r, db.StateScopeRejected)
}

func (s *Server) taskScopeSetState(w http.ResponseWriter, r *http.Request, state string) {
	if rejectMalformedActionBody(w, r) {
		return
	}
	t, ok := s.m.Task(r.PathValue("id"))
	if !ok {
		writeErr(w, 404, "task not found")
		return
	}
	as := s.m.Assets()
	if as == nil {
		writeErr(w, 503, "asset store 未启用")
		return
	}
	taskID, _ := strconv.ParseInt(t.ID, 10, 64)
	scopeID, err := strconv.ParseInt(r.PathValue("sid"), 10, 64)
	if err != nil {
		writeErr(w, 400, "invalid scope id")
		return
	}
	ts, err := as.SetTaskScopeState(taskID, scopeID, state, "operator")
	if errors.Is(err, db.ErrTaskScopeNotPending) {
		if exists, e := as.TaskScopeExists(taskID, scopeID); e == nil && !exists {
			writeErr(w, 404, "scope row not found")
			return
		}
		writeErr(w, 409, "该范围不在待审批状态（可能已批准或已拒绝）")
		return
	}
	if err != nil {
		writeInternalError(w, "api", err)
		return
	}
	writeJSON(w, 200, ts)
}

// taskQuarantineList / taskQuarantineDelete 暴露 S1b 资产隔离区：越界资产只登记为
// 全局资产，运营者可从任务页查看并丢弃，或批准范围后重新入库。
func (s *Server) taskQuarantineList(w http.ResponseWriter, r *http.Request) {
	t, ok := s.m.Task(r.PathValue("id"))
	if !ok {
		writeErr(w, 404, "task not found")
		return
	}
	as := s.m.Assets()
	if as == nil {
		writeErr(w, 503, "asset store 未启用")
		return
	}
	taskID, _ := strconv.ParseInt(t.ID, 10, 64)
	rows, err := as.ListAssetQuarantine(taskID)
	if err != nil {
		writeInternalError(w, "api", err)
		return
	}
	writeJSON(w, 200, map[string]any{"quarantine": rows})
}

func (s *Server) taskQuarantineDelete(w http.ResponseWriter, r *http.Request) {
	if rejectMalformedActionBody(w, r) {
		return
	}
	t, ok := s.m.Task(r.PathValue("id"))
	if !ok {
		writeErr(w, 404, "task not found")
		return
	}
	as := s.m.Assets()
	if as == nil {
		writeErr(w, 503, "asset store 未启用")
		return
	}
	taskID, _ := strconv.ParseInt(t.ID, 10, 64)
	qid, err := strconv.ParseInt(r.PathValue("qid"), 10, 64)
	if err != nil {
		writeErr(w, 400, "invalid quarantine id")
		return
	}
	okDeleted, err := as.DeleteAssetQuarantine(taskID, qid)
	if err != nil {
		writeInternalError(w, "api", err)
		return
	}
	if !okDeleted {
		writeErr(w, 404, "quarantine row not found")
		return
	}
	writeJSON(w, 200, map[string]bool{"ok": true})
}

// taskScopeViolations 返回最近的越界记录与近 24 小时计数（S2 闸 4）。
func (s *Server) taskScopeViolations(w http.ResponseWriter, r *http.Request) {
	t, ok := s.m.Task(r.PathValue("id"))
	if !ok {
		writeErr(w, 404, "task not found")
		return
	}
	as := s.m.Assets()
	if as == nil {
		writeErr(w, 503, "asset store 未启用")
		return
	}
	taskID, _ := strconv.ParseInt(t.ID, 10, 64)
	limit := 50
	if v := strings.TrimSpace(r.URL.Query().Get("limit")); v != "" {
		if n, err := strconv.Atoi(v); err == nil {
			limit = n
		}
	}
	rows, err := as.ListScopeViolations(taskID, limit)
	if err != nil {
		writeInternalError(w, "api", err)
		return
	}
	count, _ := as.CountScopeViolationsSince(taskID, time.Now().Add(-24*time.Hour))
	writeJSON(w, 200, map[string]any{"violations": rows, "count_24h": count})
}

func (s *Server) taskScopeDelete(w http.ResponseWriter, r *http.Request) {
	t, ok := s.m.Task(r.PathValue("id"))
	if !ok {
		writeErr(w, 404, "task not found")
		return
	}
	as := s.m.Assets()
	if as == nil {
		writeErr(w, 503, "asset store 未启用")
		return
	}
	taskID, _ := strconv.ParseInt(t.ID, 10, 64)
	scopeID, err := strconv.ParseInt(r.PathValue("sid"), 10, 64)
	if err != nil {
		writeErr(w, 400, "invalid scope id")
		return
	}
	deleted, err := as.DeleteTaskScope(taskID, scopeID)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	if !deleted {
		writeErr(w, 404, "scope row not found")
		return
	}
	writeJSON(w, 200, map[string]bool{"ok": true})
}

func (s *Server) frontier(w http.ResponseWriter, r *http.Request) {
	t := s.m.ResolveTask(r.URL.Query().Get("task"))
	if t == nil {
		writeJSON(w, 200, []any{})
		return
	}
	fr, _ := t.Store.Frontier(atoiDefault(r.URL.Query().Get("limit"), 100))
	writeJSON(w, 200, taskNodeDTOs(fr))
}

func (s *Server) findings(w http.ResponseWriter, r *http.Request) {
	// 无 task 参数 → 全局「发现」页：从独立 findings 表读取（任务删除后 finding 依然保留）。
	// 带 task 参数 → 仅该任务（任务概览/发现 Tab 用），从 exploration_nodes 读（任务在则节点在）。
	q := r.URL.Query()
	taskParam := q.Get("task")
	if taskParam == "" {
		// 带 page/limit → 服务端分页 {items,total,...}；不带 → 裸数组（dashboard 汇总用，
		// 与 intents 端点的兼容策略一致）。筛选/排序统一下推到 SQL。
		if q.Get("page") == "" && q.Get("limit") == "" {
			fs, _ := s.m.pg.ListFindings(500)
			assets := s.resolveFindingAssets(fs)
			out := make([]FindingDTO, 0, len(fs))
			for _, f := range fs {
				out = append(out, findingFromDB(f, assets))
			}
			writeJSON(w, 200, out)
			return
		}
		page := findingPaginationParam(q.Get("page"), 1, 0)
		limit := findingPaginationParam(q.Get("limit"), 20, 200)
		fs, total, err := s.m.pg.ListFindingsPage(findingFilterFromQuery(q), page, limit)
		if err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		assets := s.resolveFindingAssets(fs)
		out := make([]FindingDTO, 0, len(fs))
		for _, f := range fs {
			out = append(out, findingFromDB(f, assets))
		}
		writeJSON(w, 200, map[string]any{"items": out, "total": total, "page": page, "page_size": limit})
		return
	}
	t := s.m.ResolveTask(taskParam)
	if t == nil {
		writeJSON(w, 200, []any{})
		return
	}
	f, err := t.Store.ListByKind(db.KindFinding, 200)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	tid, _ := strconv.ParseInt(t.ID, 10, 64)
	meta, err := s.m.pg.FindingMetaByNodeID(tid)
	if err != nil {
		log.Printf("[findings] task=%s meta: %v", t.ID, err)
	}
	var aidSet []int64
	for _, m := range meta {
		aidSet = append(aidSet, m.AssetIDs...)
	}
	assets := s.resolveAssetIDs(aidSet)
	out := findingDTOsForTask(t, f, meta, assets)

	// Related-task findings are a live, read-only view. Provenance metadata lets
	// the task UI suppress mutation affordances while retaining stable ids.
	sources, err := t.Store.DirectSourceStores()
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	for _, source := range sources {
		nodes, listErr := source.Store.ListByKind(db.KindFinding, 200)
		if listErr != nil {
			writeErr(w, 500, listErr.Error())
			return
		}
		for _, node := range nodes {
			node.SourceTaskID = source.Task.TaskID
			node.Inherited = true
		}
		sourceMeta, metaErr := s.m.pg.FindingMetaByNodeID(source.Task.TaskID)
		if metaErr != nil {
			log.Printf("[findings] source_task=%d meta: %v", source.Task.TaskID, metaErr)
		}
		var sourceAssetIDs []int64
		for _, item := range sourceMeta {
			sourceAssetIDs = append(sourceAssetIDs, item.AssetIDs...)
		}
		out = append(out, findingDTOsForOwner(
			i64s(source.Task.TaskID),
			source.Task.Description,
			nodes,
			sourceMeta,
			s.resolveAssetIDs(sourceAssetIDs),
		)...)
	}
	writeJSON(w, 200, out)
}

// normFilter maps the frontend's "all" sentinel (and empty) to "" so the DB layer
// treats it as no filter.
func normFilter(v string) string {
	if v == "all" {
		return ""
	}
	return v
}

// resolveFindingAssets loads every asset anchored by the given findings, keyed by
// id, so each finding DTO can render its assets' labels.
func (s *Server) resolveFindingAssets(fs []*db.DBFinding) map[int64]*db.Asset {
	var ids []int64
	for _, f := range fs {
		ids = append(ids, f.AssetIDs...)
	}
	return s.resolveAssetIDs(ids)
}

// resolveAssetIDs de-dupes ids and loads their asset rows into an id→asset map.
func (s *Server) resolveAssetIDs(ids []int64) map[int64]*db.Asset {
	assets := map[int64]*db.Asset{}
	seen := map[int64]bool{}
	var uniq []int64
	for _, id := range ids {
		if id > 0 && !seen[id] {
			seen[id] = true
			uniq = append(uniq, id)
		}
	}
	if len(uniq) == 0 {
		return assets
	}
	list, err := s.m.pg.Assets().GetByIDs(uniq)
	if err != nil {
		log.Printf("[findings] resolve assets: %v", err)
	}
	for _, a := range list {
		assets[a.ID] = a
	}
	return assets
}

// findingStats serves the whole-table aggregates (stat cards + vuln-class filter)
// for the paginated 发现 page.
func (s *Server) findingStats(w http.ResponseWriter, r *http.Request) {
	st, err := s.m.pg.FindingStats()
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, st)
}

// getFinding returns one finding by its standalone-table id (DTO finding_id),
// with anchored assets resolved for display.
func (s *Server) getFinding(w http.ResponseWriter, r *http.Request) {
	id := int64(atoiDefault(r.PathValue("id"), 0))
	if id <= 0 {
		writeErr(w, 400, "bad finding id")
		return
	}
	f, err := s.m.pg.GetFinding(id)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	if f == nil {
		writeErr(w, 404, "finding not found")
		return
	}
	assets := s.resolveAssetIDs(f.AssetIDs)
	dto := findingFromDB(f, assets)
	if contextTaskID := strings.TrimSpace(r.URL.Query().Get("context_task")); contextTaskID != "" {
		contextTask := s.m.ResolveTask(contextTaskID)
		if contextTask == nil {
			writeErr(w, 404, "context task not found")
			return
		}
		sourceTaskID, inherited, allowed := findingProvenanceInTask(contextTask, f.TaskID)
		if !allowed {
			writeErr(w, 404, "finding not available in task context")
			return
		}
		dto.SourceTaskID = sourceTaskID
		dto.Inherited = inherited
	}
	writeJSON(w, 200, dto)
}

// findingsExport 导出发现页的漏洞。
//
//	scope   = filtered（沿用页面筛选）| all（全部）| selected（勾选的 ids）
//	format  = md-single（整合一份 .md）| md-zip（一漏洞一 .md,打包 zip）
//	          | csv | json
//	ids     = 逗号分隔的 finding id（scope=selected 时必填）
//	筛选参数 severity/status/vulnclass/task_id/q/sort 与列表接口一致（scope=filtered 用）。
func (s *Server) findingsExport(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	scope := q.Get("scope")
	format := q.Get("format")

	var ids []int64
	var filter db.FindingFilter
	switch scope {
	case "selected":
		for _, part := range strings.Split(q.Get("ids"), ",") {
			part = strings.TrimSpace(part)
			if part == "" {
				continue
			}
			id, err := strconv.ParseInt(part, 10, 64)
			if err != nil || id <= 0 {
				writeErr(w, 400, "bad finding id: "+part)
				return
			}
			ids = append(ids, id)
		}
		if len(ids) == 0 {
			writeErr(w, 400, "no findings selected")
			return
		}
	case "all":
		// 空 filter = 不加任何条件。
	case "filtered", "":
		filter = findingFilterFromQuery(q)
	default:
		writeErr(w, 400, "bad scope: "+scope)
		return
	}

	fs, err := s.m.pg.ListFindingsForExport(filter, ids)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}

	stage, err := os.MkdirTemp("", "pojun-finding-export-")
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	defer os.RemoveAll(stage)
	if err = s.evidenceStore().StageFindingsExport(r.Context(), fs, stage, format == "md-zip"); err != nil {
		evidenceError(w, err)
		return
	}
	now := time.Now()
	stamp := now.Format("20060102-150405")
	setDownload := func(contentType, filename string) {
		w.Header().Set("Content-Type", contentType)
		w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="%s"`, filename))
	}

	switch format {
	case "md-single":
		setDownload("text/markdown; charset=utf-8", "findings-"+stamp+".md")
		_, _ = w.Write([]byte(report.FindingsMarkdown(fs, now)))
	case "md-zip":
		path := filepath.Join(stage, "findings.zip")
		if err := buildFindingsEvidenceZip(path, fs, stage, now); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		file, err := os.Open(path)
		if err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		defer file.Close()
		setDownload("application/zip", "findings-"+stamp+".zip")
		http.ServeContent(w, r, "findings.zip", now, file)
	case "docx-zip":
		// 批量 Word 导出（v0.4.48）：每条漏洞生成独立 .docx 并打包 zip。
		for _, f := range fs {
			fCopy := *f
			names := s.reportAssetNames([]*db.DBFinding{&fCopy})
			retests, _ := s.m.pg.ListFindingRetests(fCopy.ID)
			customer := ""
			classification := "内部资料 · 仅限授权方"
			if fCopy.TaskID != nil && *fCopy.TaskID > 0 {
				if tt := s.m.ResolveTask(strconv.FormatInt(*fCopy.TaskID, 10)); tt != nil {
					customer = s.taskCustomerNames(tt)
				}
			}
			doc := report.BuildFindingDocx(report.FindingDocxInput{
				Finding:        &fCopy,
				GeneratedAt:    now,
				AssetNameMap:   names,
				Retests:        retests,
				Customer:       customer,
				Classification: classification,
				ArtifactImage: func() func(int64) ([]byte, string, bool) {
					if fCopy.TaskID == nil || *fCopy.TaskID <= 0 {
						return nil
					}
					return s.artifactImageResolver(strconv.FormatInt(*fCopy.TaskID, 10), fCopy.ID)
				}(),
			})
			fname := findingDocName(fCopy.ID, fCopy.Name)
			docFile := filepath.Join(stage, fname)
			file, err := os.Create(docFile)
			if err != nil {
				writeErr(w, 500, err.Error())
				return
			}
			if err = doc.Encode(file); err != nil {
				file.Close()
				writeErr(w, 500, err.Error())
				return
			}
			file.Close()
		}
		zipPath := filepath.Join(stage, "findings-word-"+stamp+".zip")
		if err := zipDocxFiles(stage, zipPath); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		file, err := os.Open(zipPath)
		if err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		defer file.Close()
		setDownload("application/zip", "findings-word-"+stamp+".zip")
		http.ServeContent(w, r, "findings-word-"+stamp+".zip", now, file)
	case "csv":
		setDownload("text/csv; charset=utf-8", "findings-"+stamp+".csv")
		_, _ = w.Write(report.FindingsCSV(fs))
	case "json":
		assets := s.resolveFindingAssets(fs)
		out := make([]FindingDTO, 0, len(fs))
		for _, f := range fs {
			for i := range f.TrafficBindings {
				f.TrafficBindings[i].Snapshot.ReqHead = ""
				f.TrafficBindings[i].Snapshot.RespHead = ""
			}
			out = append(out, findingFromDB(f, assets))
		}
		setDownload("application/json; charset=utf-8", "findings-"+stamp+".json")
		enc := json.NewEncoder(w)
		enc.SetIndent("", "  ")
		_ = enc.Encode(out)
	default:
		writeErr(w, 400, "bad format: "+format)
	}
}

func findingProvenanceInTask(contextTask *Task, findingTaskID *int64) (sourceTaskID string, inherited, allowed bool) {
	if contextTask == nil || findingTaskID == nil {
		return "", false, false
	}
	contextID, err := strconv.ParseInt(contextTask.ID, 10, 64)
	if err != nil {
		return "", false, false
	}
	if *findingTaskID == contextID {
		return "", false, true
	}
	for _, sourceID := range contextTask.lifecycleSnapshot().SourceTaskIDs {
		if sourceID == *findingTaskID {
			return i64s(sourceID), true, true
		}
	}
	return "", false, false
}

// findingLineage returns the exploration sub-DAG from the task root to this
// finding's node — the finding node + all its ancestors + edges among them — so
// the detail page can show "how this finding was reached". Empty {nodes,edges}
// when the finding has no node/task (e.g. the originating task was deleted).
func (s *Server) findingLineage(w http.ResponseWriter, r *http.Request) {
	id := int64(atoiDefault(r.PathValue("id"), 0))
	if id <= 0 {
		writeErr(w, 400, "bad finding id")
		return
	}
	f, err := s.m.pg.GetFinding(id)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	if f == nil {
		writeErr(w, 404, "finding not found")
		return
	}
	empty := map[string]any{"nodes": []any{}, "edges": []any{}}
	if f.NodeID == nil || f.TaskID == nil {
		writeJSON(w, 200, empty)
		return
	}
	t := s.m.ResolveTask(i64s(*f.TaskID))
	if t == nil {
		writeJSON(w, 200, empty)
		return
	}
	nodes, edges, err := t.Store.FindingLineage(*f.NodeID)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"nodes": taskNodeDTOs(nodes), "edges": edgeDTOs(edges)})
}

// patchFinding partially updates a finding: any subset of {status, severity}.
// The id is the standalone findings-table id (DTO finding_id). Severity edits are
// mirrored onto the originating exploration node so the per-task view stays in
// sync. Returns the updated finding DTO.
func (s *Server) patchFinding(w http.ResponseWriter, r *http.Request) {
	id := int64(atoiDefault(r.PathValue("id"), 0))
	if id <= 0 {
		writeErr(w, 400, "bad finding id")
		return
	}
	var body struct {
		Status    *string `json:"status"`
		Severity  *string `json:"severity"`
		Name      *string `json:"name"`
		VulnClass *string `json:"vulnclass"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
		writeErr(w, 400, "bad json: "+err.Error())
		return
	}
	if body.Status == nil && body.Severity == nil && body.Name == nil && body.VulnClass == nil {
		writeErr(w, 400, "nothing to update: provide status/severity/name/vulnclass")
		return
	}
	if body.Status != nil {
		if !db.ValidFindingStatus(*body.Status) {
			writeErr(w, 400, "bad status: "+*body.Status)
			return
		}
		// 走带通知的版本：状态更新与「状态变更推送事件」在同一事务里落库，
		// 避免出现状态已改而推送事件丢失的窗口。事件登记失败不影响状态更新，
		// 所以只记日志、不向调用方报错。
		from, found, notified, err := s.m.pg.SetFindingStatusWithNotify(r.Context(), id, *body.Status)
		if err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		if !found {
			writeErr(w, 404, "finding not found")
			return
		}
		if !notified && from != *body.Status {
			log.Printf("[notify] 状态变更事件未登记 finding=%d %s→%s（状态已更新）", id, from, *body.Status)
		}
		// 改为 confirmed 时后台自动富化一次（失败静默；已有富化则跳过）。
		if *body.Status == db.FindingConfirmed && from != db.FindingConfirmed {
			s.triggerAutoEnrich(id)
		}
	}
	if body.Severity != nil {
		if !db.ValidSeverity(*body.Severity) {
			writeErr(w, 400, "bad severity: "+*body.Severity)
			return
		}
		n, err := s.m.pg.SetFindingSeverity(id, *body.Severity)
		if err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		if n == 0 {
			writeErr(w, 404, "finding not found")
			return
		}
	}
	if body.Name != nil {
		n, err := s.m.pg.SetFindingName(id, strings.TrimSpace(*body.Name))
		if err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		if n == 0 {
			writeErr(w, 404, "finding not found")
			return
		}
	}
	if body.VulnClass != nil {
		n, err := s.m.pg.SetFindingVulnClass(id, strings.TrimSpace(*body.VulnClass))
		if err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		if n == 0 {
			writeErr(w, 404, "finding not found")
			return
		}
	}
	f, err := s.m.pg.GetFinding(id)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	if f == nil {
		writeErr(w, 404, "finding not found")
		return
	}
	writeJSON(w, 200, findingFromDB(f, s.resolveAssetIDs(f.AssetIDs)))
}

// deleteFinding removes a finding (findings row + originating exploration node).
// id is the standalone findings-table id (DTO finding_id).
func (s *Server) deleteFinding(w http.ResponseWriter, r *http.Request) {
	id := int64(atoiDefault(r.PathValue("id"), 0))
	if id <= 0 {
		writeErr(w, 400, "bad finding id")
		return
	}
	n, err := s.m.pg.DeleteFinding(id)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	if n == 0 {
		writeErr(w, 404, "finding not found")
		return
	}
	writeJSON(w, 200, map[string]any{"deleted": true, "id": id})
}

func (s *Server) intents(w http.ResponseWriter, r *http.Request) {
	t := s.m.ResolveTask(r.URL.Query().Get("task"))
	if t == nil {
		// Back-compat: bare list shape when the task can't be resolved.
		writeJSON(w, 200, []any{})
		return
	}
	q := r.URL.Query()
	limit := min(atoiDefault(q.Get("limit"), 300), 500)
	// No paging params → preserve the legacy bare-array response so existing callers
	// (and the poll) keep working unchanged.
	if q.Get("before") == "" && q.Get("page") == "" {
		in, err := t.Store.ListByKind(db.KindIntent, limit)
		if err != nil {
			log.Printf("[intents] task=%s limit=%d: %v", t.ID, limit, err)
			writeErr(w, 500, err.Error())
			return
		}
		writeJSON(w, 200, taskNodeDTOs(in))
		return
	}
	// Paged form: ?before=<id> (or ?page as a marker) → {items, has_more} so the
	// worker session list can reach past the old fixed 300 boundary on scroll. It
	// also includes immutable intent results from directly related tasks; those
	// rows never participate in this task's frontier or claim path.
	before := int64(atoiDefault(q.Get("before"), 0))
	in, hasMore, err := taskIntentHistoryPage(t.Store, before, limit, false, 0)
	if err != nil {
		log.Printf("[intents] task=%s before=%d limit=%d: %v", t.ID, before, limit, err)
		writeErr(w, 500, err.Error())
		return
	}
	sources, err := t.Store.DirectSourceStores()
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	for _, source := range sources {
		items, sourceMore, sourceErr := taskIntentHistoryPage(source.Store, before, limit, true, source.Task.TaskID)
		if sourceErr != nil {
			writeErr(w, 500, sourceErr.Error())
			return
		}
		in = append(in, items...)
		hasMore = hasMore || sourceMore
	}
	sort.Slice(in, func(i, j int) bool { return in[i].ID > in[j].ID })
	if len(in) > limit {
		in = in[:limit]
		hasMore = true
	}
	writeJSON(w, 200, map[string]any{"items": taskNodeDTOs(in), "has_more": hasMore})
}

func inheritedIntentResult(state string) bool {
	switch state {
	case "done", "blocked", "exhausted", "stopped":
		return true
	default:
		return false
	}
}

// inheritedGraphSnapshot exposes immutable source-task history without leaking
// work that is still open or running. Edges are filtered with the nodes so the
// response cannot contain dangling ids that reveal hidden live intent topology.
func inheritedGraphSnapshot(nodes []*db.Node, edges []db.Edge, sourceTaskID int64) ([]*db.Node, []db.Edge) {
	visible := make(map[int64]struct{}, len(nodes))
	filteredNodes := make([]*db.Node, 0, len(nodes))
	for _, node := range nodes {
		if node == nil || (node.Kind == db.KindIntent && !inheritedIntentResult(node.State)) {
			continue
		}
		node.SourceTaskID = sourceTaskID
		node.Inherited = true
		visible[node.ID] = struct{}{}
		filteredNodes = append(filteredNodes, node)
	}
	filteredEdges := make([]db.Edge, 0, len(edges))
	for _, edge := range edges {
		if _, ok := visible[edge.From]; !ok {
			continue
		}
		if _, ok := visible[edge.To]; !ok {
			continue
		}
		filteredEdges = append(filteredEdges, edge)
	}
	return filteredNodes, filteredEdges
}

// taskIntentHistoryPage returns one newest-first page for an exploration.
// A source may have many open/running intents, so keep paging until enough
// historical results are collected instead of leaking its frontier into the UI.
func taskIntentHistoryPage(store *db.ExplorationStore, before int64, limit int, inherited bool, sourceTaskID int64) ([]*db.Node, bool, error) {
	if !inherited {
		return store.ListByKindPage(db.KindIntent, before, limit)
	}
	batch := max(limit, 300)
	cursor := before
	out := make([]*db.Node, 0, limit+1)
	for {
		page, more, err := store.ListByKindPage(db.KindIntent, cursor, batch)
		if err != nil {
			return nil, false, err
		}
		for _, node := range page {
			if !inheritedIntentResult(node.State) {
				continue
			}
			node.SourceTaskID = sourceTaskID
			node.Inherited = true
			out = append(out, node)
			if len(out) > limit {
				return out[:limit], true, nil
			}
		}
		if !more || len(page) == 0 {
			return out, false, nil
		}
		cursor = page[len(page)-1].ID
	}
}

// explorationGraph returns the whole exploration chain (task graph) as nodes+edges.
func (s *Server) explorationGraph(w http.ResponseWriter, r *http.Request) {
	t := s.m.ResolveTask(r.URL.Query().Get("task"))
	if t == nil {
		writeJSON(w, 200, map[string]any{"nodes": []any{}, "edges": []any{}})
		return
	}
	nodes, err := t.Store.Nodes(2000)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	edges, err := t.Store.Edges(5000)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	sources, err := t.Store.DirectSourceStores()
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	for _, source := range sources {
		sourceNodes, nodeErr := source.Store.Nodes(2000)
		if nodeErr != nil {
			writeErr(w, 500, nodeErr.Error())
			return
		}
		sourceEdges, edgeErr := source.Store.Edges(5000)
		if edgeErr != nil {
			writeErr(w, 500, edgeErr.Error())
			return
		}
		sourceNodes, sourceEdges = inheritedGraphSnapshot(sourceNodes, sourceEdges, source.Task.TaskID)
		nodes = append(nodes, sourceNodes...)
		edges = append(edges, sourceEdges...)
	}
	writeJSON(w, 200, map[string]any{"nodes": taskNodeDTOs(nodes), "edges": edgeDTOs(edges)})
}

// explorationNodes serves the 播报板: this task's own exploration nodes as a
// paged time series (newest first unless ?order=asc), filterable by kind/state
// and a payload substring. Inherited nodes are deliberately out of scope — the
// board reports what this task is doing right now, and paging across the source
// tasks' stores would make the cursor meaningless.
// Response also carries the edges touching the page plus the neighbour nodes
// they point at, so each row can state where it came from and what it produced.
func (s *Server) explorationNodes(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	page := atoiDefault(q.Get("page"), 1)
	size := atoiDefault(q.Get("size"), 20)
	t := s.m.ResolveTask(q.Get("task"))
	if t == nil {
		writeJSON(w, 200, map[string]any{
			"items": []any{}, "total": 0, "page": page, "size": size,
			"edges": []any{}, "refs": map[string]any{},
		})
		return
	}
	filter := db.NodeFilter{
		Kinds:  csvValues(q.Get("kind")),
		States: csvValues(q.Get("state")),
		Query:  q.Get("q"),
		Asc:    q.Get("order") == "asc",
	}
	nodes, total, err := t.Store.NodesPage(filter, page, size)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	ids := make([]int64, 0, len(nodes))
	onPage := make(map[int64]bool, len(nodes))
	for _, n := range nodes {
		ids = append(ids, n.ID)
		onPage[n.ID] = true
	}
	edges, err := t.Store.EdgesTouching(ids)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	neighbourSet := map[int64]bool{}
	for _, e := range edges {
		if !onPage[e.From] {
			neighbourSet[e.From] = true
		}
		if !onPage[e.To] {
			neighbourSet[e.To] = true
		}
	}
	neighbourIDs := make([]int64, 0, len(neighbourSet))
	for id := range neighbourSet {
		neighbourIDs = append(neighbourIDs, id)
	}
	neighbours, err := t.Store.NodesByIDs(neighbourIDs)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	refs := make(map[string]TaskNodeDTO, len(neighbours))
	for _, n := range neighbours {
		refs[i64s(n.ID)] = taskNodeDTO(n)
	}
	writeJSON(w, 200, map[string]any{
		"items":  taskNodeDTOs(nodes),
		"total":  total,
		"page":   page,
		"size":   size,
		"edges":  edgeDTOs(edges),
		"refs":   refs,
		"assets": s.nodeAnchoredAssets(t, append(ids, neighbourIDs...)),
	})
}

// nodeAnchoredAssets resolves the exploration_anchors of the given nodes into
// display-ready asset labels, keyed by node id. Anchors are provenance decoration
// for the 播报板 — a failure here must not cost the caller its page, so errors are
// logged and degrade to "no assets".
func (s *Server) nodeAnchoredAssets(t *Task, nodeIDs []int64) map[string][]FindingAssetDTO {
	out := map[string][]FindingAssetDTO{}
	anchors, err := t.Store.NodeAssets(nodeIDs)
	if err != nil {
		log.Printf("[broadcast] node assets: %v", err)
		return out
	}
	var flat []int64
	for _, ids := range anchors {
		flat = append(flat, ids...)
	}
	assets := s.resolveAssetIDs(flat)
	for nodeID, ids := range anchors {
		if dtos := findingAssetDTOs(ids, assets); len(dtos) > 0 {
			out[i64s(nodeID)] = dtos
		}
	}
	return out
}

// csvValues splits a comma-separated query parameter, dropping empty entries.
func csvValues(s string) []string {
	out := []string{}
	for _, part := range strings.Split(s, ",") {
		if v := strings.TrimSpace(part); v != "" {
			out = append(out, v)
		}
	}
	return out
}

// activity returns the worker execution step log (incremental via ?since=seq).
func (s *Server) activity(w http.ResponseWriter, r *http.Request) {
	t := s.m.ResolveTask(r.URL.Query().Get("task"))
	if t == nil {
		writeJSON(w, 200, map[string]any{"items": []any{}, "cursor": 0})
		return
	}
	since := int64(atoiDefault(r.URL.Query().Get("since"), 0))
	limit := atoiDefault(r.URL.Query().Get("limit"), 300)
	var intentPtr *int64
	if iv := r.URL.Query().Get("intent"); iv != "" {
		if n, err := strconv.ParseInt(iv, 10, 64); err == nil {
			intentPtr = &n
		}
	}
	var (
		items  []db.Activity
		cursor int64
		err    error
	)
	if intentPtr != nil {
		items, cursor, err = t.Store.ActivityListWithSources(*intentPtr, since, limit)
	} else {
		items, cursor, err = t.Store.ActivityList(nil, since, limit)
	}
	if err != nil {
		log.Printf("[activity] task=%s since=%d limit=%d intent=%v: %v", t.ID, since, limit, intentPtr, err)
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"items": activityDTOs(items), "cursor": cursor})
}

// parseActivitySession maps a stable session key (main | plan | intent:<ID>) to a
// DB session filter. Goal Agent + Planner both live under worker="planner" (the
// single Plan session); a Worker session is one intent, keyed by its node id.
func parseActivitySession(sess string) (db.ActivitySessionFilter, bool) {
	switch {
	case sess == "all":
		// 零值过滤 = 整个任务全部 lane（主/规划/各 worker），供轨迹合并视图使用。
		return db.ActivitySessionFilter{}, true
	case sess == "" || sess == "main":
		// bare "main" = the current segment; caller resolves MainSeg via the store.
		return db.ActivitySessionFilter{Main: true}, true
	case strings.HasPrefix(sess, "main:"):
		seg, err := strconv.Atoi(strings.TrimPrefix(sess, "main:"))
		if err != nil || seg < 0 {
			return db.ActivitySessionFilter{}, false
		}
		return db.ActivitySessionFilter{Main: true, MainSeg: &seg}, true
	case sess == "plan":
		return db.ActivitySessionFilter{Worker: "planner"}, true
	case strings.HasPrefix(sess, "intent:"):
		id, err := strconv.ParseInt(strings.TrimPrefix(sess, "intent:"), 10, 64)
		if err != nil {
			return db.ActivitySessionFilter{}, false
		}
		return db.ActivitySessionFilter{NodeID: &id}, true
	}
	return db.ActivitySessionFilter{}, false
}

// activitySessionStore resolves a worker session against the current task and
// its direct sources. Planner/main always stay local; inherited intent sessions
// are immutable history and use the source exploration only for reads.
func activitySessionStore(t *Task, filter db.ActivitySessionFilter) (*db.ExplorationStore, int64, error) {
	if filter.NodeID == nil {
		return t.Store, 0, nil
	}
	node, err := t.Store.GetNodeWithSources(*filter.NodeID)
	if err != nil {
		return nil, 0, err
	}
	if node == nil || node.Kind != db.KindIntent {
		return nil, 0, nil
	}
	if !node.Inherited {
		return t.Store, 0, nil
	}
	if !inheritedIntentResult(node.State) {
		return nil, 0, nil
	}
	sources, err := t.Store.DirectSourceStores()
	if err != nil {
		return nil, 0, err
	}
	for _, source := range sources {
		if source.Task.TaskID == node.SourceTaskID {
			return source.Store, source.Task.TaskID, nil
		}
	}
	return nil, 0, nil
}

// activityHistory serves one reverse-paginated page of a session's activity history.
// The latest page (no ?before) opens a session; ?before=<id> pulls the older page on
// scroll-up. snapshot_cursor is the TASK-level max id at query time — the client uses
// it to open the single task SSE at since=snapshot_cursor so history (id<=cursor) and
// the live tail (id>cursor) meet with no gap and no overlap.
func (s *Server) activityHistory(w http.ResponseWriter, r *http.Request) {
	t := s.m.ResolveTask(r.URL.Query().Get("task"))
	if t == nil {
		writeErr(w, 404, "task not found")
		return
	}
	q := r.URL.Query()
	sess := q.Get("session")
	filter, ok := parseActivitySession(sess)
	if !ok {
		writeErr(w, 400, "bad session")
		return
	}
	if filter.Main && filter.MainSeg == nil { // bare "main" → the current segment
		seg, err := t.Store.CurrentMainSeg()
		if err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		filter.MainSeg = &seg
	}
	before := int64(atoiDefault(q.Get("before"), 0))
	limit := min(atoiDefault(q.Get("limit"), 200), 500) // cap so one request can't pull an unbounded slice
	store, sourceTaskID, err := activitySessionStore(t, filter)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	if store == nil {
		writeErr(w, 404, "session not found")
		return
	}
	// The browser tails only this task's broadcaster. Keep the SSE join cursor
	// local even when the opened worker transcript comes from a related task.
	snapshot, err := t.Store.ActivityMaxID()
	if err != nil {
		log.Printf("[activity/history] task=%s session=%s snapshot: %v", t.ID, sess, err)
		writeErr(w, 500, err.Error())
		return
	}
	var items []db.Activity
	var hasMore bool
	if sourceTaskID > 0 {
		// Source sessions are readable only while the intent remains terminal. The
		// DB query also removes model reasoning/accounting rows from inherited data.
		items, hasMore, err = store.ActivityPageForTerminalIntent(*filter.NodeID, before, limit)
	} else {
		items, hasMore, err = store.ActivityPage(filter, before, limit)
	}
	if err != nil {
		log.Printf("[activity/history] task=%s session=%s before=%d limit=%d: %v", t.ID, sess, before, limit, err)
		writeErr(w, 500, err.Error())
		return
	}
	if sourceTaskID > 0 {
		for i := range items {
			items[i].SourceTaskID = sourceTaskID
			items[i].Inherited = true
		}
	}
	earliest := before
	if len(items) > 0 {
		earliest = items[0].ID
	}
	writeJSON(w, 200, map[string]any{
		"items":           activityDTOs(items),
		"snapshot_cursor": snapshot,
		"earliest_cursor": earliest,
		"has_more":        hasMore,
	})
}

// tokenStats returns per-worker token usage (input/output/cache read/write) for a
// task — main agent, planner, and each work#N.
func (s *Server) tokenStats(w http.ResponseWriter, r *http.Request) {
	t := s.m.ResolveTask(r.URL.Query().Get("task"))
	if t == nil {
		writeJSON(w, 200, map[string]any{
			"workers":  []db.TokenUsage{},
			"sessions": []db.SessionTokenUsage{},
			"total":    tokenTotalDTO(db.TokenUsage{}),
		})
		return
	}
	stats, err := t.Store.TokenStatsByWorker()
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	sessions, err := t.Store.TokenStatsBySession()
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	total, err := t.Store.TokenTotal() // whole-task total (all agents)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"workers": stats, "sessions": sessions, "total": tokenTotalDTO(total)})
}

// tokenDailyStats returns global token consumption aggregated by calendar day
// (UTC) across all tasks for the past ?days=N days (default 30).
func (s *Server) tokenDailyStats(w http.ResponseWriter, r *http.Request) {
	days := atoiDefault(r.URL.Query().Get("days"), 30)
	if s.m.pg == nil {
		writeJSON(w, 200, []any{})
		return
	}
	buckets, err := s.m.pg.TokenDailyAll(days)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	if buckets == nil {
		buckets = []db.DailyTokenBucket{}
	}
	writeJSON(w, 200, buckets)
}

// conversationTokens returns per-conversation token summaries so the dashboard can
// merge chat (conversation) usage into its per-profile / daily token stats — which
// otherwise count only task (exploration) usage.
func (s *Server) conversationTokens(w http.ResponseWriter, r *http.Request) {
	if s.m.pg == nil {
		writeJSON(w, 200, []any{})
		return
	}
	rows, err := s.m.pg.ConversationTokenSummaries()
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, rows)
}

// streamActivity is the live SSE tail: it replays history after ?since=<seq>, then
// pushes each newly appended activity for the task. The seq cursor makes history +
// live join gap-free; on reconnect the client passes its last seq to catch any
// dropped events. Optional ?intent=<id> scopes the stream to one worker session.
// getLogs returns recent backend log lines (Seq > since), newest-last.
func (s *Server) getLogs(w http.ResponseWriter, r *http.Request) {
	since := int64(atoiDefault(r.URL.Query().Get("since"), 0))
	limit := atoiDefault(r.URL.Query().Get("limit"), 500)
	lines, cursor := logSink.recent(since, limit)
	writeJSON(w, 200, map[string]any{"items": lines, "cursor": cursor})
}

// getLogsHistory returns older log lines from the DB (before a given db_id).
// GET /api/logs/history?before=<db_id>&limit=200
// Returns {items:[LogLine], has_more: bool}.
func (s *Server) getLogsHistory(w http.ResponseWriter, r *http.Request) {
	if s.m.pg == nil {
		writeJSON(w, 200, map[string]any{"items": []any{}, "has_more": false})
		return
	}
	before := int64(atoiDefault(r.URL.Query().Get("before"), 0))
	limit := atoiDefault(r.URL.Query().Get("limit"), 200)
	if limit > 500 {
		limit = 500
	}
	// If no before given, return the most recent DB rows (mirrors ring restore).
	var (
		rows []*db.DBLog
		err  error
	)
	if before <= 0 {
		rows, err = s.m.pg.RecentLogs(limit)
	} else {
		rows, err = s.m.pg.ListLogsBefore(before, limit)
	}
	if err != nil {
		writeErr(w, 500, "db: "+err.Error())
		return
	}
	items := make([]LogLine, 0, len(rows))
	for _, r := range rows {
		items = append(items, LogLine{
			DBID:  r.ID,
			TS:    r.CreatedAt.Format(time.RFC3339),
			Level: r.Level,
			Tag:   r.Tag,
			Text:  r.Text,
		})
	}
	writeJSON(w, 200, map[string]any{"items": items, "has_more": len(rows) == limit})
}

// streamLogs is the live SSE tail of the backend log: replays history after
// ?since=<seq>, then pushes each new line.
func (s *Server) streamLogs(w http.ResponseWriter, r *http.Request) {
	flusher, ok := w.(http.Flusher)
	if !ok {
		writeErr(w, 500, "streaming unsupported")
		return
	}
	since := int64(atoiDefault(r.URL.Query().Get("since"), 0))
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("Connection", "keep-alive")
	w.Header().Set("X-Accel-Buffering", "no")

	ch, unsub := logSink.subscribe()
	defer unsub()
	send := func(l LogLine) {
		b, _ := json.Marshal(l)
		fmt.Fprintf(w, "data: %s\n\n", b)
		flusher.Flush()
	}
	lines, cursor := logSink.recent(since, 1000)
	for _, l := range lines {
		send(l)
	}
	if cursor > since {
		since = cursor
	}
	flusher.Flush()

	ctx := r.Context()
	ping := time.NewTicker(20 * time.Second)
	defer ping.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case l, ok := <-ch:
			if !ok {
				return
			}
			if l.Seq <= since {
				continue
			}
			since = l.Seq
			send(l)
		case <-ping.C:
			fmt.Fprint(w, ": ping\n\n")
			flusher.Flush()
		}
	}
}

func (s *Server) streamActivity(w http.ResponseWriter, r *http.Request) {
	t := s.m.ResolveTask(r.URL.Query().Get("task"))
	if t == nil {
		writeErr(w, 404, "task not found")
		return
	}
	flusher, ok := w.(http.Flusher)
	if !ok {
		writeErr(w, 500, "streaming unsupported")
		return
	}
	var intentPtr *int64
	if iv := r.URL.Query().Get("intent"); iv != "" {
		if n, err := strconv.ParseInt(iv, 10, 64); err == nil {
			intentPtr = &n
		}
	}
	// Cursor precedence: the browser's automatic reconnect sends Last-Event-ID (the
	// last id it received) — trust it over the query so an auto-reconnect resumes
	// exactly where it dropped. A fresh/manual connect has no header and passes
	// since=<snapshot_cursor> from the history page instead.
	since := int64(atoiDefault(r.URL.Query().Get("since"), 0))
	if le := r.Header.Get("Last-Event-ID"); le != "" {
		if n, err := strconv.ParseInt(le, 10, 64); err == nil {
			since = n
		}
	}

	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("Connection", "keep-alive")
	w.Header().Set("X-Accel-Buffering", "no") // disable proxy buffering

	// Subscribe BEFORE replaying history so events in between aren't lost; dedup the
	// overlap by skipping channel events whose id was already replayed.
	ch, unsub := s.engine.Broadcaster().Subscribe(t.ID)
	defer unsub()

	// Emit a standard SSE id: line so the browser echoes it as Last-Event-ID on
	// auto-reconnect (see cursor precedence above).
	sendSSE := func(a db.Activity) {
		b, _ := json.Marshal(activityDTO(a))
		fmt.Fprintf(w, "id: %d\ndata: %s\n\n", a.ID, b)
		flusher.Flush()
	}

	// Compensate the DB backlog after `since` in batches until caught up. This is the
	// gap between the history snapshot and the live tail — NOT the first-page history
	// (that's the /activity/history endpoint). A long task can have far more than one
	// batch, so loop instead of a single fixed read; on a query error log it and close
	// so the client reconnects and retries from its last id (broadcast is lossy — the
	// DB is the source of truth). The Broadcaster keeps buffering live events meanwhile;
	// the id<=since skip below drops any that this replay already covered.
	const replayBatch = 500
	for {
		items, cursor, err := t.Store.ActivityList(intentPtr, since, replayBatch)
		if err != nil {
			log.Printf("[activity/stream] task=%s replay since=%d: %v", t.ID, since, err)
			return
		}
		for _, a := range items {
			sendSSE(a)
		}
		if cursor > since {
			since = cursor
		}
		if len(items) < replayBatch {
			break
		}
	}
	flusher.Flush()

	ctx := r.Context()
	ping := time.NewTicker(20 * time.Second)
	defer ping.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case a, ok := <-ch:
			if !ok {
				return
			}
			if a.ID <= since {
				continue // already replayed
			}
			if intentPtr != nil && (a.NodeID == nil || *a.NodeID != *intentPtr) {
				continue // scoped session: only this intent's steps
			}
			since = a.ID
			sendSSE(a)
		case <-ping.C:
			fmt.Fprint(w, ": ping\n\n")
			flusher.Flush()
		}
	}
}

// activityDetail lazily returns the full detail blob for one step.
func (s *Server) activityDetail(w http.ResponseWriter, r *http.Request) {
	t := s.m.ResolveTask(r.URL.Query().Get("task"))
	if t == nil {
		writeErr(w, 404, "no task")
		return
	}
	seq, _ := strconv.ParseInt(r.PathValue("seq"), 10, 64)
	d, err := taskActivityDetail(t, seq)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"detail": d})
}

// taskActivityDetail keeps the legacy local-task behavior (including thinking
// rows), while inherited details are restricted to terminal worker intents.
// This prevents a guessed global activity id from exposing source planner/main
// or in-flight transcripts.
func taskActivityDetail(t *Task, seq int64) (string, error) {
	return t.Store.ActivityDetailWithSources(seq)
}

func (s *Server) getTraffic(w http.ResponseWriter, r *http.Request) {
	tr := s.m.Traffic()
	if tr == nil {
		writeJSON(w, 200, map[string]any{"enabled": false, "exchanges": []any{}})
		return
	}
	q := r.URL.Query()
	page := atoiDefault(q.Get("page"), 0)
	size := atoiDefault(q.Get("size"), 100)
	ex, matched, _ := tr.Page(traffic.PageQuery{
		Host:    q.Get("host"),
		Method:  q.Get("method"),
		Query:   q.Get("q"),
		Body:    q.Get("body"),
		Path:    q.Get("path"),
		Status:  q.Get("status"),
		RespMin: int64(atoiDefault(q.Get("resp_min"), -1)),
		RespMax: int64(atoiDefault(q.Get("resp_max"), -1)),
		Sort:    q.Get("sort"),
		Order:   q.Get("order"),
	}, page, size)
	count, _ := tr.Count() // global total, for the stat card
	writeJSON(w, 200, map[string]any{
		"enabled":   s.m.TrafficEnabled(), // reflect the capture toggle
		"proxy":     s.m.ProxyAddr(),
		"count":     count,   // total recorded (unfiltered)
		"total":     matched, // rows matching the current filter (for pagination)
		"page":      page,
		"size":      size,
		"exchanges": trafficDTOs(ex),
	})
}

// getTrafficHosts returns distinct recorded hosts with counts, for the page's
// target picker (pick a host → filter the list, then delete it).
func (s *Server) getTrafficHosts(w http.ResponseWriter, r *http.Request) {
	tr := s.m.Traffic()
	if tr == nil {
		writeJSON(w, 200, map[string]any{"hosts": []any{}})
		return
	}
	hosts, err := tr.Hosts()
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"hosts": hosts})
}

// deleteTraffic removes recorded traffic for every host containing the query's
// host substring (the page's host filter is substring-based, so what you
// filtered is what gets deleted): index rows + each host's file tree, then
// garbage-collects blobs no remaining exchange references. Empty host → 400.
// Returns the number of exchanges deleted.
func (s *Server) deleteTraffic(w http.ResponseWriter, r *http.Request) {
	tr := s.m.Traffic()
	if tr == nil {
		writeErr(w, 404, "traffic disabled")
		return
	}
	host := strings.TrimSpace(r.URL.Query().Get("host"))
	if host == "" {
		writeErr(w, 400, "missing host")
		return
	}
	n, err := tr.DeleteHost(host)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"deleted": n})
}

// deleteTrafficHosts removes traffic for a set of EXACT hosts (JSON body
// {"hosts": [...]}) — the batch path for the page's multi-select delete. Exact
// match, so picking "api.example.com" never sweeps "api.example.com.cn".
// Returns the number of exchanges deleted.
func (s *Server) deleteTrafficHosts(w http.ResponseWriter, r *http.Request) {
	tr := s.m.Traffic()
	if tr == nil {
		writeErr(w, 404, "traffic disabled")
		return
	}
	var req struct {
		Hosts []string `json:"hosts"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, 400, "invalid body")
		return
	}
	hosts := make([]string, 0, len(req.Hosts))
	for _, h := range req.Hosts {
		if h = strings.TrimSpace(h); h != "" {
			hosts = append(hosts, h)
		}
	}
	if len(hosts) == 0 {
		writeErr(w, 400, "missing hosts")
		return
	}
	n, err := tr.DeleteHostsExact(hosts)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"deleted": n})
}

// deleteAllTraffic purges every recorded exchange, then compacts the index so
// the space is actually returned to the filesystem — an emptied index is the one
// moment a full rewrite is cheap. Evidence already bound to a finding lives in
// the evidence store and is deliberately left alone. Returns the number of
// exchanges deleted and the bytes of index reclaimed.
func (s *Server) deleteAllTraffic(w http.ResponseWriter, r *http.Request) {
	tr := s.m.Traffic()
	if tr == nil {
		writeErr(w, 404, "traffic disabled")
		return
	}
	n, reclaimed, err := tr.DeleteAll()
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"deleted": n, "reclaimed": reclaimed})
}

// getTrafficExchange returns the full raw request/response of one exchange,
// read on demand from the traffic tree (bodies are not in the paged list).
func (s *Server) getTrafficExchange(w http.ResponseWriter, r *http.Request) {
	tr := s.m.Traffic()
	if tr == nil {
		writeErr(w, 404, "traffic disabled")
		return
	}
	id := r.URL.Query().Get("id")
	if id == "" {
		writeErr(w, 400, "missing id")
		return
	}
	req, resp, err := tr.Get(id)
	if err != nil {
		writeErr(w, 404, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"req": req, "resp": resp})
}

// getTrafficBlob streams one oversized body by its sha256. Bodies past the inline
// threshold are not carried by the exchange endpoint — it returns a preview plus
// an "@blob sha256:<hash>" pointer — so this is how the UI fetches them whole.
// Streamed rather than buffered: these are the bodies too large to hold in memory.
func (s *Server) getTrafficBlob(w http.ResponseWriter, r *http.Request) {
	tr := s.m.Traffic()
	if tr == nil {
		writeErr(w, 404, "traffic disabled")
		return
	}
	hash := strings.TrimSpace(r.URL.Query().Get("hash"))
	if hash == "" {
		writeErr(w, 400, "missing hash")
		return
	}
	f, size, err := tr.Blob(hash)
	if err != nil {
		writeErr(w, 404, err.Error())
		return
	}
	defer f.Close()
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("Content-Length", strconv.FormatInt(size, 10))
	w.Header().Set("Content-Disposition", fmt.Sprintf("attachment; filename=%q", hash+".bin"))
	if _, err := io.Copy(w, f); err != nil {
		log.Printf("[traffic] 下载 blob %s 中断：%v", hash, err)
	}
}

// getSettings returns the runtime app settings the UI toggles. The Brave API key
// is returned as a boolean presence flag (brave_key_set), never the value itself,
// so the UI can show "configured" without echoing the secret back.
func (s *Server) getSettings(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, 200, s.settingsPayload())
}

func (s *Server) settingsPayload() map[string]any {
	on, backend, braveKey, tavilyKey, proxy := s.m.WebSearch()
	dsBaseURL, dsAPIKey, dsModel := s.m.WebSearchIndependent()
	pyStored, _, _ := s.m.pg.GetSetting(settingPythonInterp)
	concOn, concLimit := s.m.ConcurrencyLimit()
	if concLimit == 0 {
		concLimit = defaultConcurrencyLimit // 关闭时也回显一个合理默认值给 UI
	}
	af := autoFinishConfigFromPG(s.m.pg)
	apc := autopilotConfigFromPG(s.m.pg)
	ib := intentBudgetFromPG(s.m.pg)
	tb := taskBudgetFromPG(s.m.pg)
	otelOn, otelEndpoint, otelRatio := otelSettingsEcho(s.m.pg)
	return map[string]any{
		"traffic_capture":               s.m.TrafficEnabled(),
		"peak_valley_enabled":           s.m.pg.GetBool(settingPeakValleyEnabled, false),
		"peak_start":                    s.peakSettingStr(settingPeakStart, "22:00"),
		"peak_end":                      s.peakSettingStr(settingPeakEnd, "06:00"),
		"peak_timezone":                 s.peakSettingStr(settingPeakTimezone, ""),
		"auto_resume_on_restart":        s.m.pg.GetBool(settingAutoResumeRestart, true),
		"traffic_mode":                  s.m.TrafficMode(),
		"traffic_retention_days":        s.trafficRetentionDays(),
		"traffic_evidence_window_hours": s.trafficEvidenceHours(),
		"traffic_evidence_max_gb":       s.trafficEvidenceMaxGB(),
		"ui_locale":                     s.uiLocale(),
		"storage_llm_keep_days":         s.llmKeepDays(),
		"storage_llm_max_rows":          s.llmMaxRows(),
		"tool_visibility_limit":         toolVisibilityLimitFromPG(s.m.pg),
		"agent_traffic_binding":         s.m.pg.GetBool(settingAgentTrafficBinding, false),
		"scope_auto_approve":            scopeAutoApproveFromPG(s.m.PG()),
		"llm_record":                    s.m.LLMRecordEnabled(),
		"web_search_enabled":            on,
		"web_search_backend":            backend,
		"brave_key_set":                 strings.TrimSpace(braveKey) != "",
		"tavily_key_set":                strings.TrimSpace(tavilyKey) != "",
		"web_search_base_url":           dsBaseURL,                   // DeepSeek 独立搜索 base_url；空=回退激活 LLM 配置
		"web_search_api_key_set":        strings.TrimSpace(dsAPIKey) != "",
		"web_search_model":              dsModel,                     // 兼容保留：原生搜索接口不使用模型，忽略
		"web_search_proxy":              proxy,                       // 独立出口代理(http/https/socks5)，空=直连
		"global_proxy":                  s.m.GlobalProxy(),           // 全局出口代理(http/https/socks5)，所有目标流量走它，空=直连
		"install_proxy":                 s.installProxy(),            // 装机代理：只用于宿主工具安装(apt/GitHub下载)，与目标流量无关
		"python_interpreter":            strings.TrimSpace(pyStored), // 用户/自动设的值(空=用运行时检测)
		"workers":                       s.m.Workers(),               // 并发工作 agent 数(默认3)；对之后启动的任务生效
		// 冷节点压缩的输出预算与墙钟上限。0 = 用默认值(32768 token / 20 分钟)。
		"compaction_max_tokens":      s.m.CompactionTokens(),
		"compaction_timeout_seconds": s.m.CompactionTimeout(),
		"compaction_max_members":     s.m.CompactionMaxMembers(),
		// B10:压缩器钉住的 LLM 配置 id。0=跟随规划器(历史行为);>0=压缩调用永远
		// 跑在指定配置上(不参与任务链轮转)。对之后启动的任务/运行中任务的下一轮生效。
		"compactor_profile_id":     s.m.CompactorProfileID(),
		"task_concurrency_enabled": concOn,    // 任务并发上限开关(默认关)
		"task_concurrency_limit":   concLimit, // 同时运行任务上限(开启后默认5)
		// 任务自动收尾（v0.5.0）：连续无新增 / 覆盖率达标 / 最大规划轮数。
		"auto_finish_enabled":      af.Enabled,
		"auto_finish_idle_rounds":  af.IdleRounds,
		"auto_finish_min_rounds":   af.MinRounds,
		"auto_finish_coverage_pct": af.CoveragePct,
		"auto_finish_max_rounds":   af.MaxRounds,
		// 派发节流（v0.4.68）：本轮新增上限阈值；串行前置闸门默认关。
		"intent_queue_limit":   intentQueueLimitFromPG(s.m.pg),
		"intent_requires_gate": intentRequiresGateFromPG(s.m.pg),
		// 自主推进（v0.4.68）：默认开关 / 停滞窗口 / deadline 延长上限 / 续杯波次。
		"autopilot_default":        apc.Default,
		"autopilot_stall_minutes":  apc.StallMinutes,
		"autopilot_max_extensions": apc.MaxExtensions,
		"autopilot_extend_waves":   autopilotExtendWavesFromPG(s.m.pg),
		// 意图级软预算（v0.4.28）：单意图 token 到顶注入收尾提醒（不杀进程）。
		"intent_budget_enabled": ib.Enabled,
		"intent_budget_tokens":  ib.Tokens,
		// 任务级预算（v0.4.101）：0=不限；80% 预警、100% 收尾。
		"task_budget_tokens":   tb.Tokens,
		"task_budget_usd":      tb.USD,
		"task_budget_minutes":  tb.Minutes,
		"task_budget_warn_pct": tb.WarnPct,
		// 证据逐字回验（v0.4.29）：off|warn|block，默认 warn。
		"finding_evidence_verify":     evidenceVerifyModeFromPG(s.m.pg).String(),
		"tool_output_injection_guard": injectionGuardFromPG(s.m.pg),
		// LLM 轮询(故障转移)。默认关；开启后走全局激活配置的 agent 在当前配置不可用时
		// 自动切到下一个配置。bind_fallback 仅在轮询开启时有意义(默认关)。
		"llm_pool_enabled":       s.m.LLMPoolEnabled(),
		"llm_pool_bind_fallback": s.m.LLMPoolBindFallback(),
		// 操作约束注入范围(默认都开):把本任务的 allow/deny 约束拼进对应 agent 的系统提示。
		"constraints_inject_planner": s.constraintInjectPlanner(),
		"constraints_inject_worker":  s.constraintInjectWorker(),
		// 实验功能:noa 模型驱动上下文压缩(默认关)。开启后平台接入的四类 agent 由 noa
		// 接管上下文压缩,取代内置 compaction;每 run 读一次,对之后启动的 run 生效。
		"noa_compaction": s.m.NoaCompactionEnabled(),
		// 漏洞 IM 推送的全局项。渠道本身是独立资源，走 /api/notify/* 管理；
		// 这里只放「作用于全部渠道」的三项。
		"notify_enabled":             s.m.pg.GetBool(settingNotifyEnabled, true),
		"notify_public_base_url":     notifyPublicBaseURL(s.m.pg),
		"notify_digest_interval_min": notifyDigestIntervalMin(s.m.pg),
		// 三类事件默认值：新漏洞开、任务完成开、每目标达成关。渠道可单独覆盖。
		"notify_on_finding_created":  s.m.pg.GetBool(settingNotifyOnFindingCreated, true),
		"notify_on_task_completed":   s.m.pg.GetBool(settingNotifyOnTaskCompleted, true),
		"notify_on_goal_achieved":    s.m.pg.GetBool(settingNotifyOnGoalAchieved, false),
		"operator_directive":         func() string { v, _, _ := s.m.pg.GetSetting(settingOperatorDirective); return v }(),
		"operator_directive_enabled": s.m.pg.GetBool(settingOperatorDirectiveOn, false),
		// 漏洞情报/回连配置(net_context 工具读取展示给 agent)
		"egress_hint":     egressHint(s.m.pg),
		"egress_port_map": egressPortMap(s.m.pg),
		// OpenTelemetry（上游 v0.4.118 P2-3）：默认关闭；仅在配置 endpoint 时导出。
		"otel_enabled":      otelOn,
		"otel_endpoint":     otelEndpoint,
		"otel_sample_ratio": otelRatio,
	}
}

// toolVisibilityLimitFromPG 读工具 schema 可见上限；未设置/非法/<=0 时回显 0（关闭）。
// 与 agent 侧的回退顺序保持一致：DB 设置 > 环境变量 > 关闭，但设置页只展示 DB 值。
func toolVisibilityLimitFromPG(pg *db.DB) int {
	if pg == nil {
		return 0
	}
	v, ok, _ := pg.GetSetting(settingToolVisibilityLimit)
	if !ok {
		return 0
	}
	n, err := strconv.Atoi(strings.TrimSpace(v))
	if err != nil || n <= 0 {
		return 0
	}
	return n
}

// notifyPublicBaseURL 读推送回链用的外部地址。
func notifyPublicBaseURL(pg *db.DB) string {
	v, _, _ := pg.GetSetting(settingNotifyPublicBaseURL)
	return v
}

// notifyDigestIntervalMin 读汇总周期（分钟），非法或未配置时回落到默认值。
// 回显默认值而不是空串，UI 才能把当前生效值填进输入框。
func notifyDigestIntervalMin(pg *db.DB) int {
	v, ok, _ := pg.GetSetting(settingNotifyDigestMinutes)
	if !ok {
		return notifyDefaultDigestMinutes
	}
	n, err := strconv.Atoi(strings.TrimSpace(v))
	if err != nil || n <= 0 {
		return notifyDefaultDigestMinutes
	}
	return n
}

// pgDetectPython re-runs interpreter detection, stores + returns it.
func (s *Server) pgDetectPython(w http.ResponseWriter, r *http.Request) {
	p := detectPython()
	if p == "" {
		writeErr(w, 404, "未检测到 python(python3/python 均不在 PATH)")
		return
	}
	if err := s.m.pg.SetSetting(settingPythonInterp, p); err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"python_interpreter": p})
}

// putSettings applies a settings change. Toggling traffic_capture rebuilds the
// agents (applyLLM) so the new proxy/traffic-tools/prompt state takes hold — when
// off, agents get no proxy config, no traffic tools, and no proxy prompt content.
func (s *Server) putSettings(w http.ResponseWriter, r *http.Request) {
	var req struct {
		TrafficCapture       *bool   `json:"traffic_capture"`
		PeakValleyEnabled    *bool   `json:"peak_valley_enabled"`
		PeakStart            *string `json:"peak_start"`
		PeakEnd              *string `json:"peak_end"`
		PeakTimezone         *string `json:"peak_timezone"`
		AutoResumeRestart    *bool   `json:"auto_resume_on_restart"`
		TrafficMode          *string `json:"traffic_mode"` // off/evidence/full；优先于 traffic_capture
		TrafficRetentionDays *int    `json:"traffic_retention_days"`
		TrafficEvidenceHours *int    `json:"traffic_evidence_window_hours"`
		TrafficEvidenceMaxGB *int    `json:"traffic_evidence_max_gb"`
		UILocale             *string `json:"ui_locale"`
		StorageLLMKeepDays   *int    `json:"storage_llm_keep_days"`
		StorageLLMMaxRows    *int    `json:"storage_llm_max_rows"`
		AgentTrafficBinding  *bool   `json:"agent_traffic_binding"`
		LLMRecord            *bool   `json:"llm_record"` // LLM 录制开关（默认关）；即时生效，无需重建 agent
		// Web search. WebSearchEnabled/Backend toggle the tool + backend; BraveKey/TavilyKey
		// are optional — omit (null) to leave a stored key untouched, send "" to clear.
		WebSearchEnabled *bool   `json:"web_search_enabled"`
		WebSearchBackend *string `json:"web_search_backend"`
		BraveKey         *string `json:"brave_search_api_key"`
		TavilyKey        *string `json:"tavily_search_api_key"`
		WebSearchBaseURL *string `json:"web_search_base_url"` // DeepSeek 独立搜索 base_url；null=不改，""=回退激活配置
		WebSearchAPIKey  *string `json:"web_search_api_key"`  // DeepSeek 独立搜索 Key；null=不改，""=清除
		WebSearchModel   *string `json:"web_search_model"`    // 兼容保留：原生搜索接口不使用模型，忽略
		WebSearchProxy   *string `json:"web_search_proxy"`    // 独立出口代理(http/https/socks5)；null=不改，""=清空
		GlobalProxy      *string `json:"global_proxy"`       // 全局出口代理(http/https/socks5)；null=不改，""=清空(直连)
		UpdateMirrors    *string `json:"update_mirrors"`     // 更新镜像前缀候选（逗号/换行分隔）；null=不改，""=清空只用内置探测表
		InstallProxy     *string `json:"install_proxy"`      // 装机代理：宿主工具安装用；null=不改，""=清空(直连)。不触发 agent 重建
		PythonInterp     *string `json:"python_interpreter"` // 自定义脚本工具的 python 解释器路径
		Workers          *int    `json:"workers"`            // 并发工作 agent 数(>0)；对之后启动的任务生效
		// 冷节点压缩的输出预算与墙钟上限。null=不改，<=0=恢复默认。
		// 见 agent.Compactor.outTokens:思考型模型的思考长度随 max_tokens 预算
		// 线性膨胀,预算给小了模型会一直想、正文一个字都吐不出来。
		CompactionMaxTokens  *int `json:"compaction_max_tokens"`
		CompactionTimeoutSec *int `json:"compaction_timeout_seconds"`
		CompactionMaxMembers *int `json:"compaction_max_members"`
		// B10:压缩器钉住的 LLM 配置 id。null=不改；<=0=清空(恢复跟随规划器)；
		// >0=钉住该 id。生效时机：对运行中任务的下一轮(重建 bundle)与之后的新任务。
		CompactorProfile *int64 `json:"compactor_profile_id"`
		// 任务并发上限:同时「运行中」的任务数上限。关闭=不限;开启后新建任务超限则排队,有空位自动启动。
		ConcurrencyEnabled *bool `json:"task_concurrency_enabled"`
		ConcurrencyLimit   *int  `json:"task_concurrency_limit"`
		// 任务自动收尾（v0.5.0）：连续 N 轮零新增 / 覆盖率阈值 / 最大规划轮数。
		AutoFinishEnabled    *bool `json:"auto_finish_enabled"`
		AutoFinishIdleRounds *int  `json:"auto_finish_idle_rounds"`
		AutoFinishMinRounds  *int  `json:"auto_finish_min_rounds"`
		AutoFinishCoverage   *int  `json:"auto_finish_coverage_pct"`
		AutoFinishMaxRounds  *int  `json:"auto_finish_max_rounds"`
		// 意图级软预算（v0.4.28）：单意图 token 上限，500k–20M。
		IntentBudgetEnabled *bool `json:"intent_budget_enabled"`
		IntentBudgetTokens  *int  `json:"intent_budget_tokens"`
		// 任务级预算（上游 v0.4.101）：0=不限；warn_pct 50–95。
		TaskBudgetTokens  *int64   `json:"task_budget_tokens"`
		TaskBudgetUSD     *float64 `json:"task_budget_usd"`
		TaskBudgetMinutes *int     `json:"task_budget_minutes"`
		TaskBudgetWarnPct *int     `json:"task_budget_warn_pct"`
		// 授权边界守卫与跨任务去重（v0.4.63）。
		ScopeWriteGuard      *bool `json:"scope_write_guard"`
		ScopeAutoApprove     *string `json:"scope_auto_approve"` // off/covered/all：Agent 申请范围自动批准口径
		ScopeInheritWrites   *bool `json:"scope_inherit_writes"`
		NotifyCrossTaskDedup *bool `json:"notify_cross_task_dedup"`
		// 纵深缺口提醒（v0.4.63）。
		DepthNudgeEnabled *bool `json:"depth_nudge_enabled"`
		// 自主推进（v0.4.68）：默认开关 / 停滞窗口 / deadline 延长上限 / 续杯波次。
		AutopilotDefault       *bool `json:"autopilot_default"`
		AutopilotStallMinutes  *int  `json:"autopilot_stall_minutes"`
		AutopilotMaxExtensions *int  `json:"autopilot_max_extensions"`
		AutopilotExtendWaves   *int  `json:"autopilot_extend_waves"`
		// 派发节流（v0.4.68）。
		IntentQueueLimit   *int  `json:"intent_queue_limit"`
		IntentRequiresGate *bool `json:"intent_requires_gate"`
		// 证据逐字回验（v0.4.29）：off|warn|block；工具输出注入告警开关。
		EvidenceVerify *string `json:"finding_evidence_verify"`
		InjectionGuard *bool   `json:"tool_output_injection_guard"`
		// LLM 轮询(故障转移)开关 + 「绑定配置失败也兜底回轮询链」开关。两者都需要
		// 重建 provider 链才生效，走下面的 changed → applyLLM 路径。
		LLMPoolEnabled      *bool `json:"llm_pool_enabled"`
		LLMPoolBindFallback *bool `json:"llm_pool_bind_fallback"`
		// 操作约束注入范围开关(默认都开);即时生效(planner/worker 每轮读),无需重建 agent。
		ConstraintsInjectPlanner *bool `json:"constraints_inject_planner"`
		ConstraintsInjectWorker  *bool `json:"constraints_inject_worker"`
		// 实验功能:noa 上下文压缩开关(默认关);每 run 读,对之后启动的 run 生效,无需重建 agent。
		NoaCompaction *bool `json:"noa_compaction"`
		// 工具 schema 可见上限（P2-2）。0=关闭（默认），20–40 启用；每 run 读取即时生效。
		ToolVisibilityLimit *int `json:"tool_visibility_limit"`
		// 漏洞 IM 推送的全局项。三者都由投递引擎每轮读一次，改完即时生效，
		// 不需要重建 agent 或重启。
		NotifyEnabled    *bool   `json:"notify_enabled"`
		NotifyBaseURL    *string `json:"notify_public_base_url"`
		NotifyDigestMins *int    `json:"notify_digest_interval_min"`
		// 三类事件的全局开关（渠道级优先）。
		NotifyOnFindingCreated *bool   `json:"notify_on_finding_created"`
		NotifyOnTaskCompleted  *bool   `json:"notify_on_task_completed"`
		NotifyOnGoalAchieved   *bool   `json:"notify_on_goal_achieved"`
		OperatorDirective      *string `json:"operator_directive"`
		OperatorDirectiveOn    *bool   `json:"operator_directive_enabled"`
		// 漏洞情报/回连:对外可达地址说明与端口映射说明(自由文本,net_context
		// 工具读取展示给 agent)。null=不改,空串=清空。
		EgressHint    *string `json:"egress_hint"`
		EgressPortMap *string `json:"egress_port_map"`
		// OpenTelemetry（上游 v0.4.118 P2-3）：默认关闭。endpoint 为 OTLP/HTTP
		// 地址，空串=不导出；sample_ratio 取值 0–1。改完即时重建 provider。
		OTELEnabled     *bool    `json:"otel_enabled"`
		OTELEndpoint    *string  `json:"otel_endpoint"`
		OTELSampleRatio *float64 `json:"otel_sample_ratio"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	if req.ToolVisibilityLimit != nil {
		n := *req.ToolVisibilityLimit
		if n < 0 || n > 200 {
			writeErr(w, 400, "tool_visibility_limit 必须在 0–200 之间（0=关闭，建议 20–40）")
			return
		}
		if err := s.m.pg.SetSetting(settingToolVisibilityLimit, strconv.Itoa(n)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.ConstraintsInjectPlanner != nil {
		if err := s.m.pg.SetBool(settingConstraintsInjectPlanner, *req.ConstraintsInjectPlanner); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.ConstraintsInjectWorker != nil {
		if err := s.m.pg.SetBool(settingConstraintsInjectWorker, *req.ConstraintsInjectWorker); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.NoaCompaction != nil {
		// 每 run 读的解析器,切换即时对之后启动的 run 生效,无需 applyLLM 重建。
		if err := s.m.SetNoaCompaction(*req.NoaCompaction); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	// 推送全局项:投递引擎每轮重新读取,所以即时生效、无需重启。
	if req.EgressHint != nil {
		if err := s.m.pg.SetSetting("egress_hint", strings.TrimSpace(*req.EgressHint)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.EgressPortMap != nil {
		if err := s.m.pg.SetSetting("egress_port_map", strings.TrimSpace(*req.EgressPortMap)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	// OpenTelemetry：三个键统一落库后重建一次 provider（0 次或 1 次，不按字段多次）。
	otelTouched := false
	if req.OTELSampleRatio != nil {
		if *req.OTELSampleRatio < 0 || *req.OTELSampleRatio > 1 {
			writeErr(w, 400, "otel_sample_ratio 必须在 0–1 之间")
			return
		}
		if err := s.m.pg.SetSetting(settingOTELSampleRatio,
			strconv.FormatFloat(*req.OTELSampleRatio, 'f', -1, 64)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		otelTouched = true
	}
	if req.OTELEndpoint != nil {
		ep := strings.TrimSpace(*req.OTELEndpoint)
		if ep != "" && !strings.HasPrefix(ep, "http://") && !strings.HasPrefix(ep, "https://") {
			writeErr(w, 400, "otel_endpoint 需以 http:// 或 https:// 开头（空串=不导出）")
			return
		}
		if err := s.m.pg.SetSetting(settingOTELEndpoint, ep); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		otelTouched = true
	}
	if req.OTELEnabled != nil {
		if err := s.m.pg.SetBool(settingOTELEnabled, *req.OTELEnabled); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		otelTouched = true
	}
	if otelTouched {
		// 用服务生命周期 ctx，而不是请求 ctx：provider 在请求结束后仍需存活。
		s.applyTelemetry(s.ctx)
	}
	if req.NotifyEnabled != nil {
		if err := s.m.pg.SetBool(settingNotifyEnabled, *req.NotifyEnabled); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.NotifyBaseURL != nil {
		// 统一裁掉尾部斜杠:回链拼接用的是 fmt.Sprintf("%s/function/..."),
		// 留着尾部斜杠会产出 "//function/..." 这种双斜杠路径。
		base := trimTrailingSlash(strings.TrimSpace(*req.NotifyBaseURL))
		if base != "" && !strings.HasPrefix(base, "http://") && !strings.HasPrefix(base, "https://") {
			writeErr(w, 400, "回链地址需以 http:// 或 https:// 开头")
			return
		}
		if err := s.m.pg.SetSetting(settingNotifyPublicBaseURL, base); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.NotifyDigestMins != nil {
		// 下限 1 分钟:更短的周期等于实时推送,那样应该直接把渠道改成 realtime 模式。
		if *req.NotifyDigestMins < 1 || *req.NotifyDigestMins > 24*60 {
			writeErr(w, 400, "汇总周期需在 1 到 1440 分钟之间")
			return
		}
		if err := s.m.pg.SetSetting(settingNotifyDigestMinutes, strconv.Itoa(*req.NotifyDigestMins)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.NotifyOnFindingCreated != nil {
		if err := s.m.pg.SetBool(settingNotifyOnFindingCreated, *req.NotifyOnFindingCreated); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.NotifyOnTaskCompleted != nil {
		if err := s.m.pg.SetBool(settingNotifyOnTaskCompleted, *req.NotifyOnTaskCompleted); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.OperatorDirective != nil {
		directive := strings.TrimSpace(*req.OperatorDirective)
		// 乱码防呆：这段文本会原样拼进每个执行 Agent 的系统提示，一旦是
		// 「UTF-8 被按 GBK 解码」的产物（典型表现：U+FFFD 或一串生僻字），
		// 等于往提示词里塞垃圾，而且保存后没人会再检查。2026-12-12 在测试机上
		// 就出现过一次——旧构建写坏了占位符，用户点了保存，乱码从此一直生效。
		if bad, why := looksMojibake(directive); bad {
			writeErr(w, 400, "运营指令疑似乱码（"+why+"）：请粘贴正确的中文文本再保存")
			return
		}
		if err := s.m.pg.SetSetting(settingOperatorDirective, directive); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.OperatorDirectiveOn != nil {
		if err := s.m.pg.SetSetting(settingOperatorDirectiveOn, strconv.FormatBool(*req.OperatorDirectiveOn)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.NotifyOnGoalAchieved != nil {
		if err := s.m.pg.SetBool(settingNotifyOnGoalAchieved, *req.NotifyOnGoalAchieved); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.Workers != nil {
		if err := s.m.SetWorkers(*req.Workers); err != nil {
			writeErr(w, 400, err.Error())
			return
		}
	}
	if req.CompactionMaxTokens != nil {
		if err := s.m.SetCompactionTokens(*req.CompactionMaxTokens); err != nil {
			writeErr(w, 400, err.Error())
			return
		}
	}
	if req.CompactionTimeoutSec != nil {
		if err := s.m.SetCompactionTimeout(*req.CompactionTimeoutSec); err != nil {
			writeErr(w, 400, err.Error())
			return
		}
	}
	if req.CompactionMaxMembers != nil {
		if err := s.m.SetCompactionMaxMembers(*req.CompactionMaxMembers); err != nil {
			writeErr(w, 400, err.Error())
			return
		}
	}
	if req.CompactorProfile != nil {
		// 钉住的 id 不在这里校验存在性：providerForProfile 在 pin 失效时会自然
		// 落回落链（B10 语义），误指向已删配置不会把压缩打断。前端下拉只列有效配置。
		if err := s.m.SetCompactorProfileID(*req.CompactorProfile); err != nil {
			writeErr(w, 400, err.Error())
			return
		}
		// bundle 按 task 缓存，重建才会带上新 pin；重建是安全的（agent 是无状态组装器）。
		s.invalidateTaskAgents()
	}
	if req.ConcurrencyEnabled != nil || req.ConcurrencyLimit != nil {
		// 部分 PUT:未给的字段用当前值兜底,避免只改一个把另一个重置。
		curOn, curLimit := s.m.ConcurrencyLimit()
		if curLimit == 0 {
			curLimit = defaultConcurrencyLimit
		}
		on, limit := curOn, curLimit
		if req.ConcurrencyEnabled != nil {
			on = *req.ConcurrencyEnabled
		}
		if req.ConcurrencyLimit != nil {
			limit = *req.ConcurrencyLimit
		}
		if err := s.m.SetConcurrency(on, limit); err != nil {
			writeErr(w, 400, err.Error())
			return
		}
		// 立即协调一次:关闭时放行全部排队,调高上限时补位启动,不必等下一个 tick。
		go s.reconcileConcurrency()
	}
	// 任务自动收尾（v0.5.0）：即时生效，下一轮 planner 读取。
	if req.AutoFinishEnabled != nil {
		if err := s.m.pg.SetBool(settingAutoFinishEnabled, *req.AutoFinishEnabled); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.AutoFinishIdleRounds != nil {
		if *req.AutoFinishIdleRounds < 2 || *req.AutoFinishIdleRounds > 20 {
			writeErr(w, 400, "auto_finish_idle_rounds 必须在 2–20 之间")
			return
		}
		if err := s.m.pg.SetSetting(settingAutoFinishIdleRounds, strconv.Itoa(*req.AutoFinishIdleRounds)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.AutoFinishMinRounds != nil {
		if *req.AutoFinishMinRounds < 1 || *req.AutoFinishMinRounds > 50 {
			writeErr(w, 400, "auto_finish_min_rounds 必须在 1–50 之间")
			return
		}
		if err := s.m.pg.SetSetting(settingAutoFinishMinRounds, strconv.Itoa(*req.AutoFinishMinRounds)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.AutoFinishCoverage != nil {
		if *req.AutoFinishCoverage < 0 || *req.AutoFinishCoverage > 100 {
			writeErr(w, 400, "auto_finish_coverage_pct 必须在 0–100 之间（0=关闭）")
			return
		}
		if err := s.m.pg.SetSetting(settingAutoFinishCoverage, strconv.Itoa(*req.AutoFinishCoverage)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.AutoFinishMaxRounds != nil {
		if *req.AutoFinishMaxRounds < 0 || *req.AutoFinishMaxRounds > 500 {
			writeErr(w, 400, "auto_finish_max_rounds 必须在 0–500 之间（0=不限）")
			return
		}
		if err := s.m.pg.SetSetting(settingAutoFinishMaxRounds, strconv.Itoa(*req.AutoFinishMaxRounds)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.IntentBudgetEnabled != nil {
		if err := s.m.pg.SetBool(settingIntentBudgetEnabled, *req.IntentBudgetEnabled); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.IntentBudgetTokens != nil {
		if *req.IntentBudgetTokens < 500_000 || *req.IntentBudgetTokens > 20_000_000 {
			writeErr(w, 400, "intent_budget_tokens 必须在 500000–20000000 之间")
			return
		}
		if err := s.m.pg.SetSetting(settingIntentBudgetTokens, strconv.Itoa(*req.IntentBudgetTokens)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	// 任务级预算（上游 v0.4.101）：每轮规划前读取，改完对运行中任务的下一轮生效。
	if req.TaskBudgetTokens != nil {
		if *req.TaskBudgetTokens != 0 && (*req.TaskBudgetTokens < 100_000 || *req.TaskBudgetTokens > 2_000_000_000) {
			writeErr(w, 400, "task_budget_tokens 必须为 0（不限）或 100000–2000000000")
			return
		}
		if err := s.m.pg.SetSetting(settingTaskBudgetTokens, strconv.FormatInt(*req.TaskBudgetTokens, 10)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.TaskBudgetUSD != nil {
		if *req.TaskBudgetUSD < 0 || *req.TaskBudgetUSD > 1_000_000 {
			writeErr(w, 400, "task_budget_usd 必须在 0–1000000（0=不限）")
			return
		}
		if err := s.m.pg.SetSetting(settingTaskBudgetUSD, strconv.FormatFloat(*req.TaskBudgetUSD, 'f', -1, 64)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.TaskBudgetMinutes != nil {
		if *req.TaskBudgetMinutes < 0 || *req.TaskBudgetMinutes > 10080 {
			writeErr(w, 400, "task_budget_minutes 必须在 0–10080（0=不限）")
			return
		}
		if err := s.m.pg.SetSetting(settingTaskBudgetMinutes, strconv.Itoa(*req.TaskBudgetMinutes)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.TaskBudgetWarnPct != nil {
		if *req.TaskBudgetWarnPct < 50 || *req.TaskBudgetWarnPct > 95 {
			writeErr(w, 400, "task_budget_warn_pct 必须在 50–95")
			return
		}
		if err := s.m.pg.SetSetting(settingTaskBudgetWarnPct, strconv.Itoa(*req.TaskBudgetWarnPct)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}

	if req.ScopeWriteGuard != nil {
		if err := s.m.pg.SetBool("scope_write_guard", *req.ScopeWriteGuard); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.ScopeAutoApprove != nil {
		v := normalizeScopeAutoApprove(*req.ScopeAutoApprove)
		if err := s.m.pg.SetSetting("scope_auto_approve", v); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		// 策略调宽（covered/all）后把存量 pending 按新策略收口一次，无需逐条点击。
		if v != "off" {
			go s.reconcileAllTaskScopes()
		}
	}
	if req.ScopeInheritWrites != nil {
		if err := s.m.pg.SetBool("scope_inherit_writes", *req.ScopeInheritWrites); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.NotifyCrossTaskDedup != nil {
		if err := s.m.pg.SetBool("notify_cross_task_dedup", *req.NotifyCrossTaskDedup); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.DepthNudgeEnabled != nil {
		if err := s.m.pg.SetBool("depth_nudge_enabled", *req.DepthNudgeEnabled); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.IntentQueueLimit != nil {
		if *req.IntentQueueLimit < 0 || *req.IntentQueueLimit > 200 {
			writeErr(w, 400, "intent_queue_limit 必须在 0–200 之间（0=关闭节流）")
			return
		}
		if err := s.m.pg.SetSetting(settingIntentQueueLimit, strconv.Itoa(*req.IntentQueueLimit)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.IntentRequiresGate != nil {
		if err := s.m.pg.SetBool(settingIntentRequiresGate, *req.IntentRequiresGate); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.AutopilotDefault != nil {
		if err := s.m.pg.SetBool(settingAutopilotDefault, *req.AutopilotDefault); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.AutopilotStallMinutes != nil {
		if *req.AutopilotStallMinutes < 3 || *req.AutopilotStallMinutes > 120 {
			writeErr(w, 400, "autopilot_stall_minutes 必须在 3–120 之间")
			return
		}
		if err := s.m.pg.SetSetting(settingAutopilotStallMinutes, strconv.Itoa(*req.AutopilotStallMinutes)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.AutopilotMaxExtensions != nil {
		if *req.AutopilotMaxExtensions < 0 || *req.AutopilotMaxExtensions > 10 {
			writeErr(w, 400, "autopilot_max_extensions 必须在 0–10 之间（0=不延长）")
			return
		}
		if err := s.m.pg.SetSetting(settingAutopilotMaxExtensions, strconv.Itoa(*req.AutopilotMaxExtensions)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.AutopilotExtendWaves != nil {
		if *req.AutopilotExtendWaves < 0 || *req.AutopilotExtendWaves > 10 {
			writeErr(w, 400, "autopilot_extend_waves 必须在 0–10 之间（0=关闭续杯）")
			return
		}
		if err := s.m.pg.SetSetting(settingAutopilotExtendWaves, strconv.Itoa(*req.AutopilotExtendWaves)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.EvidenceVerify != nil {
		v := strings.ToLower(strings.TrimSpace(*req.EvidenceVerify))
		if v != "off" && v != "warn" && v != "block" {
			writeErr(w, 400, "finding_evidence_verify 必须是 off/warn/block")
			return
		}
		if err := s.m.pg.SetSetting(settingEvidenceVerify, v); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.InjectionGuard != nil {
		if err := s.m.pg.SetBool(settingInjectionGuard, *req.InjectionGuard); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.PythonInterp != nil {
		if err := s.m.pg.SetSetting(settingPythonInterp, strings.TrimSpace(*req.PythonInterp)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.LLMRecord != nil {
		// 录制器每次调用读取该标志，切换即时生效，无需 applyLLM 重建。
		if err := s.m.SetLLMRecordEnabled(*req.LLMRecord); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	changed := false
	if req.LLMPoolEnabled != nil {
		if err := s.m.SetLLMPoolEnabled(*req.LLMPoolEnabled); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		changed = true // the provider chain itself changes shape → rebuild
	}
	if req.LLMPoolBindFallback != nil {
		if err := s.m.SetLLMPoolBindFallback(*req.LLMPoolBindFallback); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		changed = true
	}
	if req.LLMPoolEnabled != nil || req.LLMPoolBindFallback != nil {
		// Pinned tasks' planner/worker and per-profile chat agents hold providers
		// built under the OLD switch state — drop them so they pick up the new one.
		s.invalidateProfileAgents()
	}
	if req.PeakValleyEnabled != nil {
		if err := s.m.pg.SetBool(settingPeakValleyEnabled, *req.PeakValleyEnabled); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.PeakStart != nil {
		if _, _, err := parseHHMM(*req.PeakStart); err != nil {
			writeErr(w, 400, "peak_start 格式错误："+err.Error())
			return
		}
		if err := s.m.pg.SetSetting(settingPeakStart, strings.TrimSpace(*req.PeakStart)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.PeakEnd != nil {
		if _, _, err := parseHHMM(*req.PeakEnd); err != nil {
			writeErr(w, 400, "peak_end 格式错误："+err.Error())
			return
		}
		if err := s.m.pg.SetSetting(settingPeakEnd, strings.TrimSpace(*req.PeakEnd)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.PeakTimezone != nil {
		tz := strings.TrimSpace(*req.PeakTimezone)
		if tz != "" {
			if _, lErr := time.LoadLocation(tz); lErr != nil {
				writeErr(w, 400, "peak_timezone 无效："+lErr.Error())
				return
			}
		}
		if err := s.m.pg.SetSetting(settingPeakTimezone, tz); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.AutoResumeRestart != nil {
		if err := s.m.pg.SetBool(settingAutoResumeRestart, *req.AutoResumeRestart); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.AgentTrafficBinding != nil {
		if err := s.m.pg.SetBool(settingAgentTrafficBinding, *req.AgentTrafficBinding); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.TrafficMode != nil {
		if err := s.m.SetTrafficMode(*req.TrafficMode); err != nil {
			writeErr(w, http.StatusBadRequest, err.Error())
			return
		}
		changed = true
	} else if req.TrafficCapture != nil {
		// 旧客户端只有 bool：true 映射到全量，false 关闭。
		if err := s.m.SetTrafficEnabled(*req.TrafficCapture); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		changed = true
	}
	if req.TrafficRetentionDays != nil {
		days := *req.TrafficRetentionDays
		if days < 0 || days > maxTrafficRetentionDays {
			writeErr(w, 400, fmt.Sprintf("traffic_retention_days 必须在 0-%d 之间", maxTrafficRetentionDays))
			return
		}
		if err := s.m.pg.SetSetting(settingTrafficRetentionDays, strconv.Itoa(days)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	for _, item := range []struct {
		key   string
		value *int
		max   int
		label string
	}{
		{settingTrafficEvidenceHours, req.TrafficEvidenceHours, maxTrafficEvidenceHours, "traffic_evidence_window_hours"},
		{settingTrafficEvidenceMaxGB, req.TrafficEvidenceMaxGB, maxTrafficEvidenceMaxGB, "traffic_evidence_max_gb"},
		{settingStorageLLMKeepDays, req.StorageLLMKeepDays, maxStorageLLMKeepDays, "storage_llm_keep_days"},
		{settingStorageLLMMaxRows, req.StorageLLMMaxRows, maxStorageLLMMaxRows, "storage_llm_max_rows"},
	} {
		if item.value == nil {
			continue
		}
		if *item.value < 0 || *item.value > item.max {
			writeErr(w, http.StatusBadRequest, fmt.Sprintf("%s 必须在 0-%d 之间（0=关闭）", item.label, item.max))
			return
		}
		if err := s.m.pg.SetSetting(item.key, strconv.Itoa(*item.value)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	// 界面语言（v0.4.138）：五语目录；非法值 400。写 settings 表 + 刷新缓存。
	if req.UILocale != nil {
		loc := i18n.NormalizeLocale(*req.UILocale)
		if loc == "" {
			writeErr(w, 400, "不支持的语言；可选 zh-CN / en / ru / ja / ko")
			return
		}
		if err := s.m.pg.SetSetting("ui_locale", loc); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		s.setUILocale(loc)
	}
	if req.GlobalProxy != nil {
		if s.proxyLoopsToRecorder(*req.GlobalProxy) {
			writeErr(w, 400, "全局出口代理不能指向录制代理自身（会形成请求回环，表现为 502/录不到流量）")
			return
		}
		// Validation failure (bad scheme/host) is a client error, not a 500.
		if err := s.m.SetGlobalProxy(*req.GlobalProxy); err != nil {
			writeErr(w, 400, err.Error())
			return
		}
		changed = true // capture-off egress is baked into agents at build time → rebuild
	}
	if req.UpdateMirrors != nil {
		if err := s.saveUpdateMirrors(*req.UpdateMirrors); err != nil {
			writeErr(w, 400, err.Error())
			return
		}
		// 缓存已在 saveUpdateMirrors 里失效；不动 agent（与目标流量无关）。
	}
	if req.InstallProxy != nil {
		raw := strings.TrimSpace(*req.InstallProxy)
		// 复用助手侧的同一套校验：只允许 http/https/socks5 且必须带 host:port，
		// 挡掉换行/空格（该值会被拼进 apt 的 Acquire 选项）。
		clean, err := hostd.ValidateProxy(raw)
		if err != nil {
			writeErr(w, 400, "安装代理无效："+err.Error())
			return
		}
		if err := s.m.pg.SetSetting(settingInstallProxy, clean); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		// 只影响后续安装动作，不改变 agent 行为，无需 applyLLM 重建。
	}
	if req.WebSearchEnabled != nil || req.WebSearchBackend != nil || req.BraveKey != nil || req.TavilyKey != nil || req.WebSearchProxy != nil ||
		req.WebSearchBaseURL != nil || req.WebSearchAPIKey != nil || req.WebSearchModel != nil {
		// Fill unspecified fields from current state so a partial PUT doesn't reset them.
		on, backend, _, _, _ := s.m.WebSearch()
		if req.WebSearchEnabled != nil {
			on = *req.WebSearchEnabled
		}
		if req.WebSearchBackend != nil {
			backend = *req.WebSearchBackend
		}
		if err := s.m.SetWebSearch(on, backend, req.BraveKey, req.TavilyKey, req.WebSearchProxy, req.WebSearchBaseURL, req.WebSearchAPIKey, req.WebSearchModel); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		changed = true
	}
	if changed {
		// rebuild agents so the new proxy/tools/prompt/web-search take hold (only if LLM configured).
		s.cfgMu.Lock()
		cfg, on := s.llmCfg, s.llmOn
		s.cfgMu.Unlock()
		if on {
			if err := s.applyLLM(cfg); err != nil {
				writeErr(w, 500, err.Error())
				return
			}
		}
	}
	writeJSON(w, 200, s.settingsPayload())
}

// testWebSearch runs a real "test" search with the given (or currently saved)
// backend/proxy/key to verify the config can actually reach a search backend —
// mirroring testLLM. Backend/proxy come from the request (so the form's unsaved
// edits are tested); empty API keys fall back to stored values so the user need
// not retype them. Always 200 with {ok, error?, count?, backend?}.
func (s *Server) testWebSearch(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Backend   string `json:"web_search_backend"`
		Proxy     string `json:"web_search_proxy"`
		BraveKey  string `json:"brave_search_api_key"`
		TavilyKey string `json:"tavily_search_api_key"`
		BaseURL   string `json:"web_search_base_url"`
		APIKey    string `json:"web_search_api_key"`
		Model     string `json:"web_search_model"` // 兼容保留，忽略
	}
	// Empty body is fine — fall back entirely to the saved config below.
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil && err != io.EOF {
		writeErr(w, 400, err.Error())
		return
	}
	_, backend, storedBraveKey, storedTavilyKey, _ := s.m.WebSearch()
	if strings.TrimSpace(req.Backend) != "" {
		backend = req.Backend
	}
	// Proxy is taken from the form as-is (empty = direct), so testing reflects exactly
	// what's shown — including an intentional "clear proxy to test direct" before saving.
	proxy := strings.TrimSpace(req.Proxy)
	// API keys are secrets the form omits when already saved, so fall back to stored.
	braveKey := storedBraveKey
	if strings.TrimSpace(req.BraveKey) != "" {
		braveKey = req.BraveKey
	}
	tavilyKey := storedTavilyKey
	if strings.TrimSpace(req.TavilyKey) != "" {
		tavilyKey = req.TavilyKey
	}
	cfg := actool.WebSearchConfig{Backend: backend, BraveAPIKey: braveKey, TavilyAPIKey: tavilyKey, Proxy: proxy}
	// Hard cap so a slow/blocked proxy can't hang the request.
	wall := 30 * time.Second
	// deepseek 的凭据同样可以来自表单（未填写的部分回退到独立配置 / 激活配置）。
	// 原生搜索接口可能做页面摘要抽取，30s 偏紧，单独放宽到 60s。这里不预判配置
	// 能不能用——测这一下本来就是给用户自己确认的手段，真跑不通时下面的报错比
	// 预判更有信息量。
	probeQuery := "test"
	if strings.TrimSpace(backend) == deepSeekWebSearchBackend {
		cfg.DeepSeekBaseURL, cfg.DeepSeekAPIKey, _ = s.m.deepSeekSearchCreds()
		if v := strings.TrimSpace(req.BaseURL); v != "" {
			cfg.DeepSeekBaseURL = v
		}
		if v := strings.TrimSpace(req.APIKey); v != "" {
			cfg.DeepSeekAPIKey = v
		}
		if strings.TrimSpace(cfg.DeepSeekAPIKey) != "" && !deepSeekBaseUsable(cfg.DeepSeekBaseURL) {
			writeJSON(w, 200, map[string]any{"ok": false, "error": "DeepSeek Base URL 无效：官方域名必须使用 https", "backend": backend})
			return
		}
		wall = 60 * time.Second
	}
	ctx, cancel := context.WithTimeout(r.Context(), wall)
	defer cancel()
	results, err := actool.WebSearchProbe(ctx, cfg, probeQuery, 3)
	if err != nil {
		writeJSON(w, 200, map[string]any{"ok": false, "error": err.Error(), "backend": backend})
		return
	}
	if len(results) == 0 {
		writeJSON(w, 200, map[string]any{"ok": false, "error": "搜索返回 0 条结果（可能被限流或代理不通）", "backend": backend})
		return
	}
	writeJSON(w, 200, map[string]any{"ok": true, "count": len(results), "backend": backend})
}

// mainSessions lists the task's main-agent conversation segments (newest-first) and
// the current one. The frontend renders these as switchable sessions under 主 Agent.
func (s *Server) mainSessions(w http.ResponseWriter, r *http.Request) {
	t := s.m.ResolveTask(r.URL.Query().Get("task"))
	if t == nil {
		writeErr(w, 404, "task not found")
		return
	}
	list, err := t.Store.ListMainSessions()
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	current := 0
	if len(list) > 0 {
		current = list[0].Seq // newest-first
	}
	writeJSON(w, 200, map[string]any{"sessions": list, "current": current})
}

// newMainSession starts a fresh main-agent conversation segment. Only the segment
// counter advances — the task's exploration graph, assets and goal are untouched, so
// the main agent continues over the same task with a clean transcript/context.
func (s *Server) newMainSession(w http.ResponseWriter, r *http.Request) {
	t := s.m.ResolveTask(r.URL.Query().Get("task"))
	if t == nil {
		writeErr(w, 404, "task not found")
		return
	}
	if s.engine.IsDeleting(t.ID) {
		writeErr(w, 409, "任务正在删除，无法新建会话")
		return
	}
	m, err := t.Store.NewMainSession()
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"seq": m.Seq, "created_at": rfc3339(m.CreatedAt), "current": m.Seq})
}

func (s *Server) chat(w http.ResponseWriter, r *http.Request) {
	t := s.m.ResolveTask(r.URL.Query().Get("task"))
	if t == nil {
		writeErr(w, 404, "no active task")
		return
	}
	if s.engine.IsDeleting(t.ID) {
		writeErr(w, 409, "任务正在删除，无法发送新消息")
		return
	}
	// 注意:任务暂停(paused)不拦截主 Agent 对话。主 Agent 编排会话独立于 planner/
	// worker 的暂停,暂停中仍可继续对话(暂停只终止其正在进行的那一轮,见 control())。
	var req struct {
		Message     string           `json:"message"`
		Attachments []chatAttachment `json:"attachments,omitempty"` // 方式1 上传的文件(路径相对任务工作目录)
		Seg         *int             `json:"seg,omitempty"`         // 目标主会话分段;缺省=最新段
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	agentMessage, ok := s.prepareChatMentionMessage(w, req.Message)
	if !ok {
		return
	}
	// Admission is serialized with deletion's chat cancellation. Mark every chat
	// turn busy before its first activity/file write, including rule-mode turns.
	// If deletion wins the race, the second barrier check rejects this request.
	s.chatMu.Lock()
	if s.engine.IsDeleting(t.ID) {
		s.chatMu.Unlock()
		writeErr(w, 409, "任务正在删除，无法发送新消息")
		return
	}
	if s.chatBusy[t.ID] {
		s.chatMu.Unlock()
		writeErr(w, 409, "主 Agent 正在处理上一条消息，请稍候")
		return
	}
	ctx, cancel := context.WithCancelCause(s.ctx)
	ctx = agent.WithRunAdmin(ctx, s.engine.taskCreatorAdmin(t))
	ctx = intercept.WithReviewContext(ctx, "", intercept.ReviewBackground{Source: intercept.BackgroundUserMessage, Text: req.Message})
	s.chatBusy[t.ID] = true
	s.chatCancel[t.ID] = cancel
	s.chatMu.Unlock()

	// The turn belongs to whichever main-agent segment the user is chatting in (any
	// segment is interactive, like the top-level chat conversations). Stamp every
	// mainagent row with it so this turn's transcript + activity land in that segment.
	// Missing seg (older clients) falls back to the newest segment.
	mainSeg := 0
	if req.Seg != nil && *req.Seg >= 0 {
		mainSeg = *req.Seg
	} else {
		mainSeg, _ = t.Store.CurrentMainSeg()
	}
	segPtr := &mainSeg

	// Persist + broadcast the human turn so the 主 Agent 编排会话 survives page
	// reloads and updates live: the conversation lives in the activity stream as
	// worker="mainagent" (the per-task activity table, replayed via SSE). With
	// attachments, the activity's Detail carries {text, attachments} so the transcript
	// renders attachment cards.
	humanTurn := userActivityWithAttachments("mainagent", req.Message, req.Attachments)
	humanTurn.MainSeg = segPtr
	s.engine.emitActivity(t, humanTurn)
	var ma *agent.MainAgent
	if s.taskRuntimeAvailable(t, "mainagent") {
		ma = s.agentsForTask(t).main
	}
	if ma != nil {
		// Run the agent on a per-turn cancellable ctx (NOT r.Context()): the turn can
		// take minutes (multi-tool loop), and binding it to the request lifecycle meant
		// a page reload / proxy timeout cancelled it mid-run ("context canceled"). The
		// steps + final answer stream back live via SSE (worker="mainagent"), so the
		// handler returns immediately and the browser never needs to hold the request.
		go func() {
			defer func() {
				s.finishTaskChat(t.ID, cancel)
			}()
			// emit every step (thinking/tool_use/tool_result/text/result) so the main
			// agent session shows its work live, like worker/planner. The final answer
			// is the captured "result" step — no separate reply emit (would duplicate).
			emit := func(rec db.Activity) {
				rec.MainSeg = segPtr
				s.engine.emitActivity(t, rec)
			}
			maTaskID, _ := strconv.ParseInt(t.ID, 10, 64)
			resume := func() { s.reviveTask(t) } // set_goals 新增目标 → 把任务拉回 running
			// 把上传附件的【绝对路径】清单拼进发给 agent 的消息,它据此用 Read/Bash 打开文件。
			// taskDir = agent 的工作目录(CWD),与 chatUpload 落盘、ensureRunDir 一致。
			taskDir := filepath.Join(s.m.dir, "tasks", t.ID)
			agentMsg := composeAgentMessage(agentMessage, req.Attachments, taskDir)
			s.engine.BeginLLMCall(t.ID)
			_, err := ma.Chat(ctx, maTaskID, mainSeg, s.m.Assets(), t.Store, t.Goal, agentMsg, emit, t.Notify, resume, t.NotifyGoal, t.NotifyHint)
			s.engine.EndLLMCall(t.ID)
			if err != nil && ctx.Err() == nil {
				s.engine.emitActivity(t, db.Activity{Worker: "mainagent", Kind: "text", IsError: true, Summary: "（主 Agent 出错：" + err.Error() + "）", MainSeg: segPtr})
			}
		}()
		writeJSON(w, 202, map[string]any{"status": "accepted", "mode": "llm"})
		return
	}
	reply := s.fallbackChat(t, req.Message)
	s.engine.emitActivity(t, db.Activity{Worker: "mainagent", Kind: "text", Summary: reply, MainSeg: segPtr})
	s.finishTaskChat(t.ID, cancel)
	writeJSON(w, 200, map[string]any{"reply": reply, "mode": "rule"})
}

func (s *Server) cancelTaskChat(taskID string, cause error) bool {
	s.chatMu.Lock()
	cancel := s.chatCancel[taskID]
	if cancel != nil {
		cancel(cause)
	}
	s.chatMu.Unlock()
	return cancel != nil
}

func (s *Server) finishTaskChat(taskID string, cancel context.CancelCauseFunc) {
	cancel(agent.AbortChatTurnFinished)
	s.chatMu.Lock()
	delete(s.chatBusy, taskID)
	delete(s.chatCancel, taskID)
	s.chatMu.Unlock()
}

// taskChatStatus reports the authoritative state of the task's main-agent turn.
// Activity timestamps are not a reliable proxy because a tool or LLM call may run
// for minutes without emitting an intermediate frame.
func (s *Server) taskChatStatus(w http.ResponseWriter, r *http.Request) {
	t := s.m.ResolveTask(r.PathValue("id"))
	if t == nil {
		writeErr(w, http.StatusNotFound, "task not found")
		return
	}
	s.chatMu.Lock()
	running := s.chatBusy[t.ID]
	s.chatMu.Unlock()
	writeJSON(w, http.StatusOK, map[string]bool{"running": running})
}

// stopChat aborts the in-flight main-agent turn for a task (manual stop button).
// Mirrors pgStopConversation: cancels only the current turn; planner/workers are
// unaffected and continue running. The user can send a new message immediately.
func (s *Server) stopChat(w http.ResponseWriter, r *http.Request) {
	t := s.m.ResolveTask(r.PathValue("id"))
	if t == nil {
		writeErr(w, 404, "task not found")
		return
	}
	if !s.cancelTaskChat(t.ID, agent.AbortChatStoppedByUser) {
		writeJSON(w, 200, map[string]any{"status": "idle"})
		return
	}
	writeJSON(w, 200, map[string]any{"status": "stopping"})
}

// fallbackChat is the no-LLM human-steering handler: simple命令 + 态势摘要.
func (s *Server) fallbackChat(t *Task, msg string) string {
	m := strings.TrimSpace(msg)
	lower := strings.ToLower(m)
	switch {
	case strings.HasPrefix(m, "意图") || strings.HasPrefix(lower, "intent"):
		text := strings.TrimSpace(strings.TrimPrefix(strings.TrimPrefix(m, "意图"), "intent"))
		_, _ = t.Store.AddIntent(map[string]any{"summary": text}, 9, nil, "human")
		return "已注入一条高优先级意图：" + text
	case strings.HasPrefix(m, "提示") || strings.HasPrefix(lower, "hint"):
		text := strings.TrimSpace(strings.TrimPrefix(strings.TrimPrefix(m, "提示"), "hint"))
		_, _ = t.Store.AddNode(db.KindHint, map[string]any{"text": text}, 0, "active", "human", nil)
		return "已记录提示，规划者下次会读到：" + text
	default:
		assetCounts, _ := s.m.Assets().CountsByType()
		assets := 0
		for _, c := range assetCounts {
			assets += c
		}
		fnd, _ := t.Store.ListByKind(db.KindFinding, 1000)
		fr, _ := t.Store.Frontier(1000)
		return fmt.Sprintf("（规则模式，未配置 LLM）当前态势：资产 %d，待领意图 %d，确认发现 %d。\n可用指令：以\"意图 ...\"注入意图，\"提示 ...\"给规划者提示。", assets, len(fr), len(fnd))
	}
}

func (s *Server) getReport(w http.ResponseWriter, r *http.Request) {
	t := s.m.ResolveTask(r.URL.Query().Get("task"))
	if t == nil {
		writeErr(w, 404, "no active task")
		return
	}
	findings, _ := t.Store.ListByKind(db.KindFinding, 1000) // 纯漏洞（事实是独立的 KindFact，不进报告）
	counts := map[string]int{}
	taskID, _ := strconv.ParseInt(t.ID, 10, 64)
	for _, ty := range []string{"root_domain", "ip", "subdomain", "app", "service", "endpoint"} {
		// 只统计本任务资产；全局计数会让多任务部署的报告数字串味
		// （内部版 v0.10.25 同款修复）。
		ns, _ := s.m.Assets().QueryByTask(taskID, ty, 100000, 0)
		if len(ns) > 0 {
			counts[ty] = len(ns)
		}
	}
	goals, _ := t.Store.ListByKind(db.KindGoal, 1000)
	md := report.Markdown(report.Input{
		Title: t.Description, Goal: t.Goal, GeneratedAt: time.Now(),
		AssetCounts: counts, Findings: findings, Goals: report.GoalLines(goals),
		Coverage: s.reportCoverage(t),
	})
	w.Header().Set("Content-Type", "text/markdown; charset=utf-8")
	w.WriteHeader(200)
	_, _ = w.Write([]byte(md))
}

func (s *Server) getAudit(w http.ResponseWriter, r *http.Request) {
	t := s.m.ResolveTask(r.URL.Query().Get("task"))
	if t == nil {
		writeJSON(w, 200, []any{})
		return
	}
	writeJSON(w, 200, map[string]any{"entries": t.Guard.Audit(), "attributions": t.Guard.Attributions()})
}

// gc is a no-op stub (GC not yet implemented in the new asset store).
func (s *Server) gc(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, 200, map[string]any{"removed": 0})
}

// --- utils ---

// securityHeaders 替代了原来的 cors 中间件：前端与 API 同源部署，
// Access-Control-Allow-Origin:* 在这里没有任何正当用途，只会放宽跨站读取。
// 同时补上公网部署需要的基础安全头。
// maxAPIBody 是已认证 JSON 请求体的默认上限。绕过 decode() 直连
// json.NewDecoder 的 handler 也会被它罩住；否则认证用户可用单个超大请求打爆内存。
const maxAPIBody = 32 << 20

// limitRequestBody 给所有 API 请求体设上限。两个自带更大 MaxBytesReader 的
// 文件上传端点（workspace 512MB / chat 128MB）显式豁免。
func limitRequestBody(next http.Handler) http.Handler {
	exempt := map[string]bool{
		"POST /api/workspace/upload": true,
		"POST /api/chat/upload":      true,
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if exempt[r.Method+" "+r.URL.Path] {
			next.ServeHTTP(w, r)
			return
		}
		if r.ContentLength > maxAPIBody {
			writeErr(w, http.StatusRequestEntityTooLarge,
				fmt.Sprintf("请求体过大（上限 %d MB）", maxAPIBody>>(10*3)))
			return
		}
		r.Body = http.MaxBytesReader(w, r.Body, maxAPIBody)
		next.ServeHTTP(w, r)
	})
}

func securityHeaders(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("X-Frame-Options", "DENY")
		h.Set("Referrer-Policy", "no-referrer")
		h.Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
		// HSTS 只在 TLS 终止（直连 TLS 或反代声明 https）且设置页开启时下发：
		// 自签证书默认关闭，否则浏览器会在用户跳过证书告警后仍强制 HTTPS。
		if tlsHSTS.Load() && (r.TLS != nil || strings.EqualFold(r.Header.Get("X-Forwarded-Proto"), "https")) {
			h.Set("Strict-Transport-Security", "max-age=15552000; includeSubDomains")
		}
		if strings.HasPrefix(r.URL.Path, "/api/") {
			// 认证响应与业务数据一律不落缓存/代理日志快照。
			h.Set("Cache-Control", "no-store")
		} else {
			// 前端静态页：禁止外连，XSS 即使执行也难以把令牌/数据外带。
			// 不引入 nonce（静态导出无法按请求生成）；artifact 另用 sandbox CSP。
			h.Set("Content-Security-Policy",
				"default-src 'self'; script-src 'self' 'unsafe-inline' 'unsafe-eval'; "+
					"style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; "+
					"font-src 'self' data:; connect-src 'self' ws: wss:; "+
					"frame-ancestors 'none'; base-uri 'self'; form-action 'self'; object-src 'none'")
		}
		next.ServeHTTP(w, r)
	})
}

// writeJSON 是全部 JSON 响应的单一出口：离开进程前对白名单展示字段做
// 实例语言本地化（见 localize.go）；超大响应（transcript/文件内容）跳过。
func writeJSON(w http.ResponseWriter, code int, v any) {
	raw, err := json.Marshal(v)
	// 两个零成本短路：实例语言是中文，或响应里根本没有中文字节。
	if err == nil && len(raw) <= localizeMaxBytes && hasHanFast(raw) {
		if loc := currentUILocale(); loc != "zh-CN" {
			var x any
			if json.Unmarshal(raw, &x) == nil {
				raw, err = json.Marshal(localizeNode(x, loc))
			}
		}
	}
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	if err != nil {
		_, _ = w.Write([]byte(`{"error":"encode failed"}`))
		return
	}
	_, _ = w.Write(raw)
}

func writeErr(w http.ResponseWriter, code int, msg string) {
	writeJSON(w, code, map[string]any{"error": msg})
}

// writeInternalError returns a generic 5xx message to the caller and logs the real
// cause server-side: database/driver details must not reach the browser.
func writeInternalError(w http.ResponseWriter, scope string, err error) {
	log.Printf("[api] %s: %v", scope, err)
	writeErr(w, http.StatusInternalServerError, "服务器内部错误")
}

func atoiDefault(s string, d int) int {
	if n, err := strconv.Atoi(s); err == nil {
		return n
	}
	return d
}

// zipDocxFiles 打包 stage 目录下的 .docx 文件为 zip（v0.4.48 批量 Word 导出）。
func zipDocxFiles(stage, zipPath string) error {
	zipFile, err := os.Create(zipPath)
	if err != nil {
		return err
	}
	defer zipFile.Close()
	zw := zip.NewWriter(zipFile)
	defer zw.Close()
	entries, err := os.ReadDir(stage)
	if err != nil {
		return err
	}
	for _, e := range entries {
		if e.IsDir() || !strings.HasSuffix(strings.ToLower(e.Name()), ".docx") {
			continue
		}
		data, err := os.ReadFile(filepath.Join(stage, e.Name()))
		if err != nil {
			continue
		}
		f, err := zw.Create(e.Name())
		if err != nil {
			continue
		}
		_, _ = f.Write(data)
	}
	return nil
}

// looksMojibake 粗筛「UTF-8 文本被按 GBK/GB18030 解码」剩下的产物。
//
// 判据（任一命中即认为不可用，宁可让用户重贴一遍）：
//   - 含 U+FFFD 替换字符：说明解码时已经丢字节，数据不可逆；
//   - 连续的「CJK 兼容区/私用区/生僻组合」超出正常中文文本的比例：
//     正常中文以常用字为主，乱码会大量落在扩展区与符号区。
//
// 只用于管理员填写的一段自由文本，不做通用编码检测。
func looksMojibake(s string) (bool, string) {
	if s == "" {
		return false, ""
	}
	runes := []rune(s)
	bad := 0
	for _, r := range runes {
		switch {
		case r == '�':
			return true, "包含替换字符 U+FFFD，字节已丢失"
		case r >= 0xE000 && r <= 0xF8FF: // 私用区
			bad++
		case r >= 0x3400 && r <= 0x4DBF: // CJK 扩展 A（生僻字，正常运营指令极少用）
			bad++
		case r >= 0xF900 && r <= 0xFAFF: // CJK 兼容区
			bad++
		}
	}
	if len(runes) >= 8 && float64(bad)/float64(len(runes)) > 0.3 {
		return true, "生僻/私用字符占比过高"
	}
	return false, ""
}


// pruneNotificationHistory 是通知历史保留策略的后台驱动（v0.12.14 下放 v0.4.137）：
// 每 24h 清理一次 90 天前的终态投递与不再被引用的已分派事件。pending/sending
// 与未分派事件永不删。通知表小，但没有保留策略会无限增长。
func (s *Server) pruneNotificationHistory() {
	if s.m == nil || s.m.pg == nil {
		return
	}
	const notifyKeepDays = 90
	run := func() {
		ctx, cancel := context.WithTimeout(s.ctx, 5*time.Minute)
		defer cancel()
		dN, eN, err := s.m.pg.PruneNotificationsBefore(ctx, time.Now().Add(-notifyKeepDays*24*time.Hour))
		if err != nil {
			log.Printf("[notify] 历史清理失败: %v", err)
			return
		}
		if dN+eN > 0 {
			log.Printf("[notify] 历史清理：删除投递 %d 条 / 事件 %d 条（保留 %d 天）", dN, eN, notifyKeepDays)
		}
	}
	run() // 启动即清一次
	t := time.NewTicker(24 * time.Hour)
	defer t.Stop()
	for {
		select {
		case <-s.ctx.Done():
			return
		case <-t.C:
			run()
		}
	}
}

// normalizeScopeAutoApprove 把设置值归一成 off/covered/all（未知按 covered）。
func normalizeScopeAutoApprove(v string) string {
	switch strings.ToLower(strings.TrimSpace(v)) {
	case "off", "none", "false":
		return "off"
	case "all", "always", "true", "on":
		return "all"
	default:
		return "covered"
	}
}

// scopeAutoApproveFromPG 读取自动批准策略；公开版缺省 all（与内部版一致：
// Agent 申请即批准，危险范围校验仍生效，错的/过宽的可由 remove_task_scope 撤回）。
// POJUN_SCOPE_AUTO_APPROVE 可覆盖数据库设置。
func scopeAutoApproveFromPG(pg *db.DB) string {
	if v := strings.TrimSpace(os.Getenv("KAIYANG_SCOPE_AUTO_APPROVE")); v != "" {
		return normalizeScopeAutoApprove(v)
	}
	if v := strings.TrimSpace(os.Getenv("POJUN_SCOPE_AUTO_APPROVE")); v != "" {
		return normalizeScopeAutoApprove(v)
	}
	if pg == nil {
		return "all"
	}
	v, ok, err := pg.GetSetting("scope_auto_approve")
	if err != nil || !ok {
		return "all"
	}
	return normalizeScopeAutoApprove(v)
}

// reconcileAllTaskScopes 把所有仍有 pending 范围的任务按当前策略收口一次。
// 设置页改 scope_auto_approve 后异步调用；策略 off 时 db 层直接返回 0。
func (s *Server) reconcileAllTaskScopes() {
	if s.m == nil || s.m.pg == nil || s.m.pg.Assets() == nil {
		return
	}
	rows, err := s.m.pg.Query(`SELECT DISTINCT task_id FROM task_scope WHERE state='pending'`)
	if err != nil {
		return
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if rows.Scan(&id) == nil && id > 0 {
			ids = append(ids, id)
		}
	}
	rows.Close()
	total := 0
	for _, id := range ids {
		n, rerr := s.m.pg.Assets().ReconcileAutoApprovableScopes(id)
		if rerr != nil {
			log.Printf("[scope] 任务 %d 自动批准失败: %v", id, rerr)
			continue
		}
		total += n
	}
	if total > 0 {
		log.Printf("[scope] 按当前策略自动批准 %d 条范围（共扫描 %d 个任务）", total, len(ids))
	}
}
