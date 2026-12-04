package sandbox

import (
	"context"
	"os"
	"path/filepath"
	"reflect"
	"runtime"
	"strings"
	"sync/atomic"
	"testing"
)

func noopLogger(string, ...any) {}

func TestModeOffPassesThrough(t *testing.T) {
	r := New(Config{Mode: ModeOff, BwrapPath: "/nonexistent/bwrap-xyz"})
	env := []string{"FOO=bar", "LD_PRELOAD=/evil.so"}
	cmd, err := r.Command(context.Background(), "echo hi", "/some/dir", env)
	if err != nil {
		t.Fatalf("Command: %v", err)
	}
	if got := cmd.Args; !reflect.DeepEqual(got, []string{"bash", "-c", "echo hi"}) {
		t.Fatalf("args = %#v", got)
	}
	if cmd.Dir != "/some/dir" {
		t.Fatalf("dir = %q", cmd.Dir)
	}
	if !reflect.DeepEqual(cmd.Env, env) {
		t.Fatalf("off 模式必须原样透传 env，got %#v", cmd.Env)
	}
}

func TestEmptyCommandRejected(t *testing.T) {
	r := New(Config{Mode: ModeOff})
	if _, err := r.Command(context.Background(), "   ", "", nil); err == nil {
		t.Fatal("空命令应报错")
	}
}

func TestUnknownModeFailsClosed(t *testing.T) {
	r := New(Config{Mode: Mode("bogus"), BwrapPath: "/nonexistent/bwrap-xyz", Logger: noopLogger})
	if got := r.Status().Mode; got != ModeEnforce {
		t.Fatalf("mode = %q, want enforce", got)
	}
	if _, err := r.Command(context.Background(), "echo hi", "", nil); err == nil {
		t.Fatal("非法 mode 应按 enforce 拒绝")
	}
}

func TestStatusInitial(t *testing.T) {
	r := New(Config{
		Mode:      ModeWarn,
		BwrapPath: "/nonexistent/bwrap-xyz",
		HostLane:  true,
		TaskRoot:  "/opt/kaiyang/data/tasks",
	})
	st := r.Status()
	if st.Mode != ModeWarn || !st.HostLane || st.TaskRoot != "/opt/kaiyang/data/tasks" {
		t.Fatalf("unexpected status: %+v", st)
	}
	if st.BwrapOK {
		t.Fatalf("不存在的 bwrap 不应标记为 OK: %+v", st)
	}
	if st.BwrapError == "" {
		t.Fatal("应给出 bwrap_error")
	}
}

func TestModeFuncHotSwitchWarnToEnforce(t *testing.T) {
	var current atomic.Value
	current.Store(ModeWarn)

	r := New(Config{
		// 静态值故意写成 enforce，验证 ModeFunc 优先。
		Mode:      ModeEnforce,
		ModeFunc:  func() Mode { return current.Load().(Mode) },
		BwrapPath: "/nonexistent/bwrap-xyz",
		Logger:    noopLogger,
	})

	cmd, err := r.Command(context.Background(), "echo hi", "", nil)
	if err != nil {
		t.Fatalf("warn 档应回退宿主而不是报错: %v", err)
	}
	if cmd.Args[0] != "bash" {
		t.Fatalf("warn 回退应执行 bash，got %#v", cmd.Args)
	}
	if got := r.Status().Mode; got != ModeWarn {
		t.Fatalf("status.mode = %q, want warn", got)
	}

	current.Store(ModeEnforce)
	if _, err := r.Command(context.Background(), "echo hi", "", nil); err == nil {
		t.Fatal("切到 enforce 后 bwrap 不可用应拒绝执行")
	}
	if got := r.Status().Mode; got != ModeEnforce {
		t.Fatalf("status.mode = %q, want enforce", got)
	}
}

func TestHostLaneFuncHotSwitch(t *testing.T) {
	var enabled atomic.Bool
	r := New(Config{
		Mode:         ModeEnforce,
		HostLaneFunc: func() bool { return enabled.Load() },
		BwrapPath:    "/nonexistent/bwrap-xyz",
		Logger:       noopLogger,
	})

	if _, err := r.Command(context.Background(), "nmap -sV 192.0.2.1", "", nil); err == nil {
		t.Fatal("host lane 关闭且 bwrap 不可用时应拒绝")
	}

	enabled.Store(true)
	cmd, err := r.Command(context.Background(), "nmap -sV 192.0.2.1", "", nil)
	if err != nil {
		t.Fatalf("host lane 开启后应放行纯扫描: %v", err)
	}
	if cmd.Args[0] != "bash" {
		t.Fatalf("host lane 应直接 bash，got %#v", cmd.Args)
	}
}

func TestSetConfigHotReload(t *testing.T) {
	r := New(Config{Mode: ModeOff})

	cmd, err := r.Command(context.Background(), "echo hi", "", []string{"A=1"})
	if err != nil || cmd.Args[0] != "bash" {
		t.Fatalf("off 模式构造失败: %v", err)
	}

	r.SetConfig(Config{
		Mode:      ModeEnforce,
		BwrapPath: "/nonexistent/bwrap-xyz",
		Logger:    noopLogger,
	})
	if got := r.Status().Mode; got != ModeEnforce {
		t.Fatalf("SetConfig 后 mode = %q", got)
	}
	if _, err := r.Command(context.Background(), "echo hi", "", nil); err == nil {
		t.Fatal("SetConfig 切到 enforce 后应拒绝")
	}
}

func TestEnforceErrorIsActionable(t *testing.T) {
	r := New(Config{Mode: ModeEnforce, BwrapPath: "/nonexistent/bwrap-xyz"})
	_, err := r.Command(context.Background(), "echo hi", "", nil)
	if err == nil {
		t.Fatal("enforce 应报错")
	}
	for _, want := range []string{"拒绝回退", "bubblewrap", "warn/off"} {
		if !strings.Contains(err.Error(), want) {
			t.Fatalf("错误信息缺少 %q: %v", want, err)
		}
	}
}

func TestTaskRootValidation(t *testing.T) {
	root := t.TempDir()
	inside := filepath.Join(root, "task-1")
	if err := os.MkdirAll(inside, 0o755); err != nil {
		t.Fatal(err)
	}
	outside := t.TempDir()

	r := New(Config{
		Mode:      ModeEnforce,
		BwrapPath: "/nonexistent/bwrap-xyz",
		TaskRoot:  root,
		Logger:    noopLogger,
	})

	if _, err := r.Command(context.Background(), "echo hi", outside, nil); err == nil {
		t.Fatal("TaskRoot 外的目录应被拒绝")
	}

	// 用 warn 档避免依赖 bwrap 预检，只验证目录校验通过。
	warn := New(Config{
		Mode:      ModeWarn,
		BwrapPath: "/nonexistent/bwrap-xyz",
		TaskRoot:  root,
		Logger:    noopLogger,
	})
	if _, err := warn.Command(context.Background(), "echo hi", inside, nil); err != nil {
		t.Fatalf("TaskRoot 内目录应通过: %v", err)
	}
}

func TestSensitiveTaskDirRejected(t *testing.T) {
	r := New(Config{Mode: ModeEnforce, BwrapPath: "/nonexistent/bwrap-xyz"})
	for _, dir := range []string{"/", "/tmp", "/etc", "/root", "/usr/bin"} {
		if _, err := r.Command(context.Background(), "echo hi", dir, nil); err == nil {
			t.Fatalf("系统目录 %q 应被拒绝", dir)
		}
	}
}

func TestHostLaneUsesFilteredEnv(t *testing.T) {
	called := false
	r := New(Config{
		Mode:      ModeEnforce,
		HostLane:  true,
		BwrapPath: "/nonexistent/bwrap-xyz",
		Logger:    noopLogger,
		EnvFilter: func(env []string) []string {
			called = true
			return []string{"ONLY=1"}
		},
	})

	dir := t.TempDir()
	cmd, err := r.Command(context.Background(), "nmap -sV 192.0.2.1", dir, []string{"SECRET=x"})
	if err != nil {
		t.Fatalf("host lane 构造失败: %v", err)
	}
	if !called {
		t.Fatal("host lane 应调用 EnvFilter")
	}
	if !reflect.DeepEqual(cmd.Env, []string{"ONLY=1"}) {
		t.Fatalf("env = %#v", cmd.Env)
	}
	if cmd.Dir != dir {
		t.Fatalf("dir = %q, want %q", cmd.Dir, dir)
	}
}

func TestHostLaneRejectsShellCommand(t *testing.T) {
	r := New(Config{
		Mode:      ModeEnforce,
		HostLane:  true,
		BwrapPath: "/nonexistent/bwrap-xyz",
		Logger:    noopLogger,
	})
	// 带管道不能走 host lane，bwrap 又不可用 => enforce 拒绝。
	if _, err := r.Command(context.Background(), "nmap -sV 192.0.2.1 | tee out", "", nil); err == nil {
		t.Fatal("带 shell 元字符的命令不得走 host lane")
	}
}

func TestDefaultEnvFilterDropsDangerousVars(t *testing.T) {
	env := []string{
		"PATH=/usr/bin:/bin",
		"HOME=/root",
		"HTTPS_PROXY=http://127.0.0.1:8080",
		"SSL_CERT_FILE=/etc/ssl/certs/ca.pem",
		"LD_PRELOAD=/evil.so",
		"BASH_ENV=/evil.sh",
		"NODE_OPTIONS=--require=/evil.js",
		"malformed-entry",
	}
	got := defaultEnvFilter(env)
	want := []string{
		"PATH=/usr/bin:/bin",
		"HOME=/root",
		"HTTPS_PROXY=http://127.0.0.1:8080",
		"SSL_CERT_FILE=/etc/ssl/certs/ca.pem",
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("filtered env = %#v, want %#v", got, want)
	}
}

func TestProbeFailureIsCached(t *testing.T) {
	r := New(Config{Mode: ModeEnforce, BwrapPath: "/nonexistent/bwrap-xyz"})
	err1 := r.Probe(context.Background())
	err2 := r.Probe(context.Background())
	if err1 == nil || err2 == nil {
		t.Fatal("不存在的 bwrap 预检应失败")
	}
	if err1.Error() != err2.Error() {
		t.Fatalf("缓存结果不一致: %v vs %v", err1, err2)
	}
	if st := r.Status(); st.BwrapOK || st.BwrapError == "" {
		t.Fatalf("失败后 Status 应标记不可用: %+v", st)
	}
}

func TestProbeSuccessAndCaching(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("bwrap 执行语义仅在 POSIX 上测试")
	}
	r := New(Config{Mode: ModeEnforce, BwrapPath: "/bin/true"})
	if !pathExists("/bin/true") {
		t.Skip("/bin/true 不存在")
	}
	if err := r.Probe(context.Background()); err != nil {
		t.Fatalf("Probe: %v", err)
	}
	st := r.Status()
	if !st.BwrapOK || st.BwrapError != "" {
		t.Fatalf("Probe 成功后 Status 异常: %+v", st)
	}
	if err := r.Probe(context.Background()); err != nil {
		t.Fatalf("第二次 Probe 应命中缓存: %v", err)
	}
}

func TestProbeResultIsCachedOnce(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("依赖 POSIX shell 脚本")
	}
	dir := t.TempDir()
	counter := filepath.Join(dir, "count")
	script := filepath.Join(dir, "fake-bwrap")
	body := "#!/bin/sh\nprintf x >> " + shellQuote(counter) + "\nexit 1\n"
	if err := os.WriteFile(script, []byte(body), 0o755); err != nil {
		t.Fatal(err)
	}

	r := New(Config{Mode: ModeEnforce, BwrapPath: script})
	if err := r.Probe(context.Background()); err == nil {
		t.Fatal("fake bwrap 应返回失败")
	}
	if err := r.Probe(context.Background()); err == nil {
		t.Fatal("第二次 Probe 应返回缓存失败")
	}
	data, err := os.ReadFile(counter)
	if err != nil {
		t.Fatal(err)
	}
	if string(data) != "x" {
		t.Fatalf("Probe 应只执行一次，实际执行 %d 次", len(data))
	}
}

func TestCommandEnforceUsesBwrap(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("依赖 /bin/true")
	}
	if !pathExists("/bin/true") {
		t.Skip("/bin/true 不存在")
	}
	root := t.TempDir()
	dir := filepath.Join(root, "task")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}

	r := New(Config{Mode: ModeEnforce, BwrapPath: "/bin/true", TaskRoot: root})
	cmd, err := r.Command(context.Background(), "nmap -sV 192.0.2.1", dir, []string{"PATH=/usr/bin"})
	if err != nil {
		t.Fatalf("Command: %v", err)
	}
	if cmd.Path != "/bin/true" {
		t.Fatalf("应以 bwrap 启动，path = %q", cmd.Path)
	}
	if !containsArg(cmd.Args, "--unshare-user") {
		t.Fatalf("缺少 --unshare-user: %#v", cmd.Args)
	}
	if containsArg(cmd.Args, "--unshare-net") {
		t.Fatal("不得隔离网络")
	}
	// bwrapEnv 会把 HOME/TMPDIR 收容进沙箱，同时保留调用方 PATH；
	// 逐项断言而不是 DeepEqual，避免新增沙箱环境变量时误报。
	env := strings.Join(cmd.Env, "\n")
	for _, want := range []string{"PATH=/usr/bin", "HOME=/home/sandbox", "TMPDIR=/tmp"} {
		if !strings.Contains(env, want) {
			t.Fatalf("env missing %q: %#v", want, cmd.Env)
		}
	}
	if strings.Contains(env, "HOME=/root") {
		t.Fatalf("不得透传宿主 HOME: %#v", cmd.Env)
	}
}

func TestCommandWarnFallsBack(t *testing.T) {
	var logs []string
	r := New(Config{
		Mode:      ModeWarn,
		BwrapPath: "/nonexistent/bwrap-xyz",
		Logger: func(format string, args ...any) {
			logs = append(logs, format)
		},
	})
	cmd, err := r.Command(context.Background(), "echo hi", "", nil)
	if err != nil {
		t.Fatalf("warn 档应回退: %v", err)
	}
	if cmd.Args[0] != "bash" {
		t.Fatalf("expected bash fallback, got %#v", cmd.Args)
	}
	if len(logs) == 0 || !strings.Contains(logs[0], "回退") {
		t.Fatalf("warn 档应日志告警，got %#v", logs)
	}
}

func shellQuote(s string) string {
	return "'" + strings.ReplaceAll(s, "'", `'\''`) + "'"
}
