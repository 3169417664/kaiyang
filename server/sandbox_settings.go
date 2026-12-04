package server

// 任务执行沙箱（bubblewrap）的设置与状态。
//
// 三档语义：
//   off     完全沿用宿主 bash（兼容旧部署）
//   warn    优先 bwrap；bwrap 不可用/自检失败时告警并回退宿主
//   enforce 必须 bwrap；不可用直接拒绝，绝不回退宿主
//
// host lane：只放行 nmap/masscan 的纯端口扫描走宿主（保留 raw socket/性能），
// 其余命令全部进沙箱。设置页可热切换，无需重启。

import (
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"github.com/3169417664/kaiyang/agent"
	"github.com/3169417664/kaiyang/sandbox"
	actool "github.com/Autumn-27/norma/tool"
)

const (
	settingSandboxMode     = "sandbox_mode"
	settingSandboxHostLane = "sandbox_host_lane"
	settingSandboxBwrap    = "sandbox_bwrap_path"
)

func (s *Server) sandboxModeValue() sandbox.Mode {
	if s == nil || s.m == nil || s.m.pg == nil {
		return sandbox.ModeOff
	}
	v, ok, err := s.m.pg.GetSetting(settingSandboxMode)
	if err != nil || !ok {
		return sandbox.ModeWarn // 默认 warning 档：能用沙箱就用，不能用告警回退
	}
	switch strings.ToLower(strings.TrimSpace(v)) {
	case "off":
		return sandbox.ModeOff
	case "enforce":
		return sandbox.ModeEnforce
	case "warn", "":
		return sandbox.ModeWarn
	default:
		// 配置写错不能静默放宽：按最严格档处理。
		return sandbox.ModeEnforce
	}
}

func (s *Server) sandboxHostLaneValue() bool {
	if s == nil || s.m == nil || s.m.pg == nil {
		return true
	}
	return s.m.pg.GetBool(settingSandboxHostLane, true)
}

func (s *Server) sandboxBwrapPathValue() string {
	if s == nil || s.m == nil || s.m.pg == nil {
		return ""
	}
	v, _, _ := s.m.pg.GetSetting(settingSandboxBwrap)
	return strings.TrimSpace(v)
}

func (s *Server) sandboxConfig() sandbox.Config {
	shimDir := s.sandboxShimDir()
	readOnly := []string{
		filepath.Join(s.dataDir, "nuclei-templates"),
		filepath.Join(s.keyDir, "nuclei-templates"),
		shimDir,
		s.skillDir,
		"/opt/SecLists",
		"/usr/share/seclists",
	}
	envFilter := func(env []string) []string {
		out := agent.SandboxEnv(env)
		pathFound := false
		for i, kv := range out {
			if strings.HasPrefix(kv, "PATH=") {
				pathFound = true
				out[i] = "PATH=" + shimDir + ":" + strings.TrimPrefix(kv, "PATH=")
				break
			}
		}
		if !pathFound {
			out = append(out, "PATH="+shimDir+":/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin")
		}
		return out
	}
	return sandbox.Config{
		Mode:         s.sandboxModeValue(),
		HostLane:     s.sandboxHostLaneValue(),
		BwrapPath:    s.sandboxBwrapPathValue(),
		TaskRoot:     filepath.Join(s.dataDir, "tasks"),
		ReadOnly:     readOnly,
		EnvFilter:    envFilter,
		Logger:       log.Printf,
		ModeFunc:     s.sandboxModeValue,
		HostLaneFunc: s.sandboxHostLaneValue,
	}
}

// ensureGitShim 写一个只读 PATH 前置 git：强制关闭 hooks/fsmonitor/credential
// helper，防止目标仓库的 .git/config 在 clone/checkout/status 时执行代码。
// 脚本放在 dataDir/sandbox-bin（只读挂进沙箱），不在任务目录里，Agent 不能改。
func (s *Server) sandboxShimDir() string {
	// 放 data 目录（可写卷），不放 /app 根：加固档 read_only 时根不可写，
	// 而 data 始终是唯一可写面。沙箱只读挂载该子目录，不暴露同级数据。
	return filepath.Join(s.dataDir, "sandbox-bin")
}

func (s *Server) ensureGitShim() {
	dir := s.sandboxShimDir()
	if err := os.MkdirAll(dir, 0o755); err != nil {
		log.Printf("[sandbox] 创建 git 垫片目录失败: %v", err)
		return
	}
	script := `#!/bin/sh
# KAIYANG sandbox git shim: 只读进入，强制覆盖仓库级可执行配置。
for g in /usr/bin/git /usr/local/bin/git /bin/git; do
  if [ -x "$g" ]; then
    GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null exec "$g" \
      -c core.hooksPath=/dev/null \
      -c core.fsmonitor=false \
      -c credential.helper= \
      -c filter.lfs.clean=cat \
      -c filter.lfs.smudge=cat \
      -c filter.lfs.process= \
      "$@"
  fi
done
echo "sandbox: git not found" >&2
exit 127
`
	path := filepath.Join(dir, "git")
	if err := os.WriteFile(path, []byte(script), 0o755); err != nil {
		log.Printf("[sandbox] 写 git 垫片失败: %v", err)
	}
}

func (s *Server) initSandbox() {
	if s == nil {
		return
	}
	s.ensureGitShim()
	s.sandbox = sandbox.New(s.sandboxConfig())
	// Norma 的三种执行路径（Bash/后台任务/PTY）统一走这里；nil 时保持原行为。
	actool.SandboxCommand = s.sandbox.Command
	go func() {
		if err := s.sandbox.Probe(s.ctx); err != nil {
			log.Printf("[sandbox] 启动自检未通过（mode=%s）：%v", s.sandboxModeValue(), err)
			return
		}
		log.Printf("[sandbox] bwrap 就绪（mode=%s，host_lane=%v）", s.sandboxModeValue(), s.sandboxHostLaneValue())
	}()
}

func (s *Server) refreshSandboxConfig() {
	if s == nil || s.sandbox == nil {
		return
	}
	s.sandbox.SetConfig(s.sandboxConfig())
	go func() {
		if err := s.sandbox.Probe(s.ctx); err != nil {
			log.Printf("[sandbox] 重新自检未通过：%v", err)
		}
	}()
}

func (s *Server) sandboxStatusPayload() map[string]any {
	st := sandbox.Status{Mode: s.sandboxModeValue(), HostLane: s.sandboxHostLaneValue(), TaskRoot: filepath.Join(s.dataDir, "tasks")}
	if s.sandbox != nil {
		st = s.sandbox.Status()
	}
	return map[string]any{
		"mode":        string(st.Mode),
		"host_lane":   st.HostLane,
		"bwrap_path":  st.BwrapPath,
		"bwrap_ok":    st.BwrapOK,
		"bwrap_error": st.BwrapError,
		"task_root":   st.TaskRoot,
	}
}

func (s *Server) getSandbox(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, 200, s.sandboxStatusPayload())
}

func (s *Server) putSandbox(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Mode      *string `json:"mode"`
		HostLane  *bool   `json:"host_lane"`
		BwrapPath *string `json:"bwrap_path"`
	}
	if err := decode(r, &req); err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	if req.Mode != nil {
		m := strings.ToLower(strings.TrimSpace(*req.Mode))
		if m != "off" && m != "warn" && m != "enforce" {
			writeErr(w, 400, "mode 必须是 off/warn/enforce")
			return
		}
		if err := s.m.pg.SetSetting(settingSandboxMode, m); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.HostLane != nil {
		if err := s.m.pg.SetBool(settingSandboxHostLane, *req.HostLane); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	if req.BwrapPath != nil {
		if err := s.m.pg.SetSetting(settingSandboxBwrap, strings.TrimSpace(*req.BwrapPath)); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
	}
	s.refreshSandboxConfig()
	writeJSON(w, 200, s.sandboxStatusPayload())
}
