// Package sandbox 提供任务命令的统一执行入口，支持三档模式：
//
//   - off：完全沿用宿主执行（bash -c），便于兼容旧部署；
//   - warn：优先用 bubblewrap 隔离执行，bwrap 不可用时告警并回退宿主；
//   - enforce：必须用 bubblewrap 隔离执行，不可用时直接拒绝，绝不回退宿主。
//
// 另提供 host lane：只放行 nmap/masscan 这类纯端口扫描，直接走宿主网络，
// 避免沙箱内缺少原始套接字/高性能抓包能力时扫描器完全不可用。host lane
// 的分类是保守白名单，任何不确定的命令一律回落沙箱。
//
// 沙箱不隔离网络（不传 --unshare-net），因此 sqlmap/nuclei 等需要访问目标
// 网络的工具仍可正常工作；隔离的是文件系统、进程、IPC、UTS 与 cgroup。
package sandbox

import (
	"context"
	"errors"
	"fmt"
	"log"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
)

// Mode 是沙箱执行模式。
type Mode string

const (
	// ModeOff 直接在宿主执行，不启用 bubblewrap。
	ModeOff Mode = "off"
	// ModeWarn 优先沙箱；bwrap 不可用时告警并回退宿主。
	ModeWarn Mode = "warn"
	// ModeEnforce 强制沙箱；bwrap 不可用时拒绝执行，绝不回退宿主。
	ModeEnforce Mode = "enforce"
)

// Config 是 Runner 的配置。
type Config struct {
	// Mode 执行模式；空值等价于 ModeOff，非法值按 ModeEnforce 处理（fail closed）。
	Mode Mode

	// ModeFunc 可选的动态模式来源，非空时优先于 Mode。
	// Runner.Command 每次调用都会读取它，因此可在设置页热切换 off/warn/enforce，
	// 无需重启进程。实现方需保证并发安全。
	ModeFunc func() Mode

	// BwrapPath bubblewrap 可执行文件路径；为空时 LookPath("bwrap")。
	BwrapPath string

	// HostLane 是否允许纯端口扫描（nmap/masscan）走宿主执行。
	HostLane bool

	// HostLaneFunc 可选的动态 host lane 开关，非空时优先于 HostLane。
	// Runner.Command 每次调用都会读取它。实现方需保证并发安全。
	HostLaneFunc func() bool

	// TaskRoot 任务目录根，例如 /opt/kaiyang/data/tasks。
	// 非空时，沙箱与 host lane 的 dir 必须位于该根目录内。
	TaskRoot string

	// ReadOnly 额外只读挂载，例如 /opt/SecLists。
	// 不存在或命中敏感路径（/root、/app、/opt/kaiyang、docker.sock 等）的条目会被跳过。
	ReadOnly []string

	// EnvFilter 可选的执行环境过滤函数，用于 allowlist。
	// 为空时使用内置的危险变量黑名单过滤。
	EnvFilter func([]string) []string

	// Logger 可选的日志函数；为空时使用标准库 log。
	Logger func(format string, args ...any)
}

// Status 描述 Runner 的当前状态，可序列化后交给前端/健康检查。
type Status struct {
	Mode       Mode   `json:"mode"`
	BwrapPath  string `json:"bwrap_path,omitempty"`
	BwrapOK    bool   `json:"bwrap_ok"`
	BwrapError string `json:"bwrap_error,omitempty"`
	HostLane   bool   `json:"host_lane"`
	TaskRoot   string `json:"task_root"`
}

// Runner 是并发安全的命令构造器。
type Runner struct {
	mu sync.Mutex

	cfg       Config
	bwrapPath string
	pathErr   error

	probed   bool
	probeErr error
}

// New 创建 Runner。它只做 bwrap 路径解析，不执行任何命令；
// 真正的 mount/user namespace 验证由 Probe 完成并缓存。
func New(cfg Config) *Runner {
	r := &Runner{}
	r.applyConfig(cfg)
	r.warnInvalidMode(cfg)
	return r
}

// SetConfig 在运行中替换配置（设置页热更新）。
// 会重新解析 bwrap 路径并让 Probe 缓存失效；下次 Command 会重新预检。
func (r *Runner) SetConfig(cfg Config) {
	r.applyConfig(cfg)
	r.warnInvalidMode(cfg)
}

func (r *Runner) applyConfig(cfg Config) {
	cfg.ReadOnly = append([]string(nil), cfg.ReadOnly...)
	path, pathErr := resolveBwrapPath(cfg.BwrapPath)

	r.mu.Lock()
	defer r.mu.Unlock()
	r.cfg = cfg
	r.bwrapPath = path
	r.pathErr = pathErr
	r.probed = false
	r.probeErr = nil
}

func (r *Runner) warnInvalidMode(cfg Config) {
	if cfg.Mode == "" {
		return
	}
	want := Mode(strings.ToLower(strings.TrimSpace(string(cfg.Mode))))
	if normalizeMode(cfg.Mode) != want {
		r.logf("sandbox: 未知 mode %q，按 enforce 处理（fail closed）", cfg.Mode)
	}
}

func normalizeMode(m Mode) Mode {
	switch Mode(strings.ToLower(strings.TrimSpace(string(m)))) {
	case "", ModeOff:
		return ModeOff
	case ModeWarn:
		return ModeWarn
	case ModeEnforce:
		return ModeEnforce
	default:
		// 配置写错时不能静默放宽，按最严格档位处理。
		return ModeEnforce
	}
}

// effectiveMode 每次调用都重新求值，支持 ModeFunc 热切换。
func effectiveMode(cfg Config) Mode {
	if cfg.ModeFunc != nil {
		return normalizeMode(cfg.ModeFunc())
	}
	return normalizeMode(cfg.Mode)
}

// effectiveHostLane 每次调用都重新求值，支持 HostLaneFunc 热切换。
func effectiveHostLane(cfg Config) bool {
	if cfg.HostLaneFunc != nil {
		return cfg.HostLaneFunc()
	}
	return cfg.HostLane
}

func (r *Runner) currentConfig() Config {
	r.mu.Lock()
	defer r.mu.Unlock()
	cfg := r.cfg
	cfg.ReadOnly = append([]string(nil), r.cfg.ReadOnly...)
	return cfg
}

// Status 返回当前状态。Probe 未运行时 BwrapOK 仅表示能找到 bwrap 可执行文件，
// 不代表 namespace 可用；需要完整结论请先调用 Probe。
func (r *Runner) Status() Status {
	r.mu.Lock()
	cfg := r.cfg
	bwrapPath, pathErr := r.bwrapPath, r.pathErr
	probed, probeErr := r.probed, r.probeErr
	r.mu.Unlock()

	st := Status{
		Mode:      effectiveMode(cfg),
		BwrapPath: bwrapPath,
		HostLane:  effectiveHostLane(cfg),
		TaskRoot:  cfg.TaskRoot,
	}
	if probed {
		st.BwrapOK = probeErr == nil
		if probeErr != nil {
			st.BwrapError = probeErr.Error()
		}
		return st
	}
	st.BwrapOK = bwrapPath != "" && pathErr == nil
	if pathErr != nil {
		st.BwrapError = pathErr.Error()
	}
	return st
}

// Probe 运行一个最小 bubblewrap 命令，验证 mount 与 user namespace 是否可用。
// 结果（成功或失败）会缓存在 Runner 中，后续调用直接返回缓存；
// SetConfig 会清空缓存。
func (r *Runner) Probe(ctx context.Context) error {
	_, err := r.ensureBwrap(ctx)
	return err
}

// ensureBwrap 在同一个临界区内完成缓存检查、预检和路径读取，
// 避免 Probe 与 SetConfig 竞争时返回未验证的路径。
func (r *Runner) ensureBwrap(ctx context.Context) (string, error) {
	if ctx == nil {
		ctx = context.Background()
	}

	r.mu.Lock()
	defer r.mu.Unlock()
	if r.probed {
		return r.bwrapPath, r.probeErr
	}
	r.probed = true
	r.probeErr = r.runProbe(ctx)
	return r.bwrapPath, r.probeErr
}

// Command 按配置返回待执行的 *exec.Cmd。它不会启动进程，调用方负责 Start/Wait。
// ModeFunc / HostLaneFunc 在每次调用时读取，因此设置页热切换无需重启。
//
// 注意：warn 模式下的“启动失败”无法在构造阶段感知，依赖 Probe 的预检结果兜底。
func (r *Runner) Command(ctx context.Context, command, dir string, env []string) (*exec.Cmd, error) {
	if ctx == nil {
		ctx = context.Background()
	}
	if strings.TrimSpace(command) == "" {
		return nil, errors.New("sandbox: command 为空")
	}

	cfg := r.currentConfig()
	mode := effectiveMode(cfg)

	// off 档：完全沿用旧行为，Dir/Env 原样透传。
	if mode == ModeOff {
		cmd := exec.CommandContext(ctx, "bash", "-c", command)
		cmd.Dir = dir
		cmd.Env = env
		return cmd, nil
	}

	if err := validateTaskDir(cfg.TaskRoot, dir); err != nil {
		return nil, err
	}

	// host lane：只放行纯端口扫描，并使用过滤后的环境。
	if effectiveHostLane(cfg) && IsHostLane(command) {
		r.logf("[sandbox] lane=host command=%s", commandHead(command))
		cmd := exec.CommandContext(ctx, "bash", "-c", command)
		cmd.Dir = dir
		cmd.Env = r.filterEnv(env)
		return cmd, nil
	}

	bwrapPath, err := r.ensureBwrap(ctx)
	if err != nil {
		if mode == ModeWarn {
			r.logf("sandbox: bubblewrap 不可用，回退宿主执行（warn 模式）: %v", err)
			cmd := exec.CommandContext(ctx, "bash", "-c", command)
			cmd.Dir = dir
			cmd.Env = env
			return cmd, nil
		}
		return nil, fmt.Errorf(
			"sandbox: mode=enforce 拒绝回退宿主执行：bubblewrap 不可用（%v）；"+
				"请安装 bubblewrap 并确认非特权 user namespace 可用"+
				"（容器需放开 seccomp/AppArmor），或将 sandbox.mode 调整为 warn/off", err)
	}

	cmd := exec.CommandContext(ctx, bwrapPath, buildBwrapArgs(command, dir, cfg.ReadOnly)...)
	cmd.Env = bwrapEnv(r.filterEnv(env))
	return cmd, nil
}

// validateTaskDir 确保 dir 位于 TaskRoot 内，并拒绝把系统目录作为可写绑定源。
func validateTaskDir(taskRoot, dir string) error {
	if dir == "" {
		return nil
	}

	clean := filepath.Clean(dir)
	if isSensitiveWritablePath(clean) {
		return fmt.Errorf("sandbox: 拒绝将系统目录 %q 作为任务目录绑定", dir)
	}

	root := strings.TrimSpace(taskRoot)
	if root == "" {
		return nil
	}

	absRoot, err := filepath.Abs(root)
	if err != nil {
		return fmt.Errorf("sandbox: TaskRoot %q 无法解析: %w", root, err)
	}
	absDir, err := filepath.Abs(clean)
	if err != nil {
		return fmt.Errorf("sandbox: 任务目录 %q 无法解析: %w", dir, err)
	}

	// 若路径已存在，解析符号链接，避免通过 symlink 逃逸 TaskRoot。
	if p, err := filepath.EvalSymlinks(absRoot); err == nil {
		absRoot = p
	}
	if p, err := filepath.EvalSymlinks(absDir); err == nil {
		absDir = p
	}

	rel, err := filepath.Rel(absRoot, absDir)
	if err != nil {
		return fmt.Errorf("sandbox: 任务目录 %q 不在 TaskRoot %q 内: %w", dir, root, err)
	}
	if rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) || filepath.IsAbs(rel) {
		return fmt.Errorf("sandbox: 任务目录 %q 逃逸出 TaskRoot %q", dir, root)
	}
	return nil
}

func isSensitiveWritablePath(clean string) bool {
	// 统一为 slash 形式，确保 Windows 上测试与 Linux 运行时判断一致。
	clean = filepath.ToSlash(filepath.Clean(clean))
	switch clean {
	case "/", "/tmp", "/home", "/run", "/proc", "/sys", "/dev",
		"/etc", "/usr", "/bin", "/sbin", "/lib", "/lib64",
		"/root", "/app", "/opt/kaiyang", "/run/kaiyang":
		return true
	}
	// 系统目录内部一律不允许作为任务目录。注意 /opt/kaiyang 只拒绝根目录：
	// 默认 TaskRoot 就是 /opt/kaiyang/data/tasks，其子目录必须可写。
	for _, root := range []string{
		"/etc", "/usr", "/bin", "/sbin", "/lib", "/lib64", "/proc", "/sys", "/dev", "/root",
	} {
		if strings.HasPrefix(clean, root+"/") {
			return true
		}
	}
	return false
}

// filterEnv 在沙箱与 host lane 下统一处理环境变量：
// 调用方未显式提供 env 时从宿主继承，但仍经过过滤，避免 nil 把全部宿主环境带进去。
func (r *Runner) filterEnv(env []string) []string {
	if env == nil {
		env = os.Environ()
	}
	env = append([]string(nil), env...)

	cfg := r.currentConfig()
	if cfg.EnvFilter != nil {
		return cfg.EnvFilter(env)
	}
	return defaultEnvFilter(env)
}

// defaultEnvFilter 丢弃常见的代码注入/动态库劫持变量，其余（PATH/HOME/代理/CA）保留。
func defaultEnvFilter(env []string) []string {
	if env == nil {
		return nil
	}
	out := make([]string, 0, len(env))
	for _, kv := range env {
		name, _, ok := strings.Cut(kv, "=")
		if !ok || name == "" {
			continue
		}
		if dangerousEnvNames[strings.ToUpper(name)] {
			continue
		}
		out = append(out, kv)
	}
	return out
}

var dangerousEnvNames = map[string]bool{
	"LD_PRELOAD":          true,
	"LD_LIBRARY_PATH":     true,
	"LD_AUDIT":            true,
	"LD_DEBUG":            true,
	"LD_DEBUG_OUTPUT":     true,
	"LD_ORIGIN_PATH":      true,
	"LD_PROFILE":          true,
	"LD_SHOW_AUXV":        true,
	"GCONV_PATH":          true,
	"GETCONF_DIR":         true,
	"HOSTALIASES":         true,
	"LOCALDOMAIN":         true,
	"RESOLV_HOST_CONF":    true,
	"RES_OPTIONS":         true,
	"MALLOC_TRACE":        true,
	"MALLOC_CONF":         true,
	"NSS_MODULES":         true,
	"BASH_ENV":            true,
	"ENV":                 true,
	"BASHOPTS":            true,
	"SHELLOPTS":           true,
	"PS4":                 true,
	"IFS":                 true,
	"CDPATH":              true,
	"GLOBIGNORE":          true,
	"PROMPT_COMMAND":      true,
	"PYTHONPATH":          true,
	"PYTHONSTARTUP":       true,
	"PYTHONHOME":          true,
	"PYTHONINSPECT":       true,
	"PERL5LIB":            true,
	"PERL5OPT":            true,
	"PERL5DB":             true,
	"RUBYLIB":             true,
	"RUBYOPT":             true,
	"NODE_OPTIONS":        true,
	"NODE_PATH":           true,
	"CLASSPATH":           true,
	"JAVA_TOOL_OPTIONS":   true,
	"_JAVA_OPTIONS":       true,
	"GIT_SSH_COMMAND":     true,
	"GIT_EXEC_PATH":       true,
	"GIT_CONFIG_GLOBAL":   true,
	"GIT_CONFIG_SYSTEM":   true,
	"SSH_ASKPASS":         true,
	"SSH_ASKPASS_REQUIRE": true,
	"SUDO_ASKPASS":        true,
	"PAGER":               true,
	"EDITOR":              true,
	"VISUAL":              true,
	"BROWSER":             true,
	"OPENSSL_CONF":        true,
	"OPENSSL_ENGINES":     true,
	"OPENSSL_MODULES":     true,
	"SSLKEYLOGFILE":       true,
}

// bwrapEnv 让 HOME/TMPDIR 落在沙箱内：bwrap 只建 /home tmpfs，不挂宿主 /root；
// 继承 HOME=/root 会让 python/pip/git 等写家目录时失败。
func bwrapEnv(env []string) []string {
	out := make([]string, 0, len(env)+4)
	seen := map[string]bool{}
	for _, kv := range env {
		k, _, ok := strings.Cut(kv, "=")
		if !ok {
			continue
		}
		switch k {
		case "HOME", "TMPDIR", "TMP", "TEMP":
			continue
		}
		seen[k] = true
		out = append(out, kv)
	}
	if !seen["PATH"] {
		out = append(out, "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin")
	}
	out = append(out, "HOME=/home/sandbox", "TMPDIR=/tmp", "TMP=/tmp", "TEMP=/tmp")
	return out
}

func commandHead(command string) string {
	line := strings.TrimSpace(strings.SplitN(command, "\n", 2)[0])
	if len(line) > 160 {
		line = line[:160]
	}
	return line
}

func (r *Runner) logf(format string, args ...any) {
	r.mu.Lock()
	logger := r.cfg.Logger
	r.mu.Unlock()

	if logger != nil {
		logger(format, args...)
		return
	}
	log.Printf(format, args...)
}
