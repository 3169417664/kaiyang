package sandbox

import (
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func argsContain(args []string, want string) bool {
	for _, a := range args {
		if a == want {
			return true
		}
	}
	return false
}

func containsArg(args []string, want string) bool {
	return argsContain(args, want)
}

// containsSeq 判断 args 中是否连续出现 seq。
func containsSeq(args []string, seq ...string) bool {
	if len(seq) == 0 {
		return true
	}
	for i := 0; i+len(seq) <= len(args); i++ {
		ok := true
		for j, want := range seq {
			if args[i+j] != want {
				ok = false
				break
			}
		}
		if ok {
			return true
		}
	}
	return false
}

func TestBuildBwrapArgsCoreFlags(t *testing.T) {
	const dir = "/opt/kaiyang/data/tasks/task-1"
	const command = "nmap -sV 192.0.2.1"
	args := buildBwrapArgs(command, dir, nil)

	for _, want := range []string{
		"--die-with-parent",
		"--new-session",
		"--unshare-user",
		"--unshare-pid",
		"--unshare-ipc",
		"--unshare-uts",
		"--unshare-cgroup",
	} {
		if !argsContain(args, want) {
			t.Fatalf("缺少参数 %s: %#v", want, args)
		}
	}

	if argsContain(args, "--unshare-net") {
		t.Fatal("不得使用 --unshare-net：目标是保留扫描器的网络能力")
	}

	for _, seq := range [][]string{
		{"--proc", "/proc"},
		{"--dev", "/dev"},
		{"--tmpfs", "/tmp"},
		{"--tmpfs", "/home"},
		{"--tmpfs", "/run"},
		{"--cap-drop", "ALL"},
		{"--bind", dir, dir},
		{"--chdir", dir},
		{"--", "/bin/bash", "-c", command},
	} {
		if !containsSeq(args, seq...) {
			t.Fatalf("缺少参数序列 %v: %#v", seq, args)
		}
	}

	if args[len(args)-1] != command {
		t.Fatalf("command 必须是最后一个参数，got %q", args[len(args)-1])
	}
}

func TestBuildBwrapArgsDoesNotMountSensitivePaths(t *testing.T) {
	args := buildBwrapArgs("nmap -sV 192.0.2.1", "/opt/kaiyang/data/tasks/task-1", nil)

	for _, forbidden := range []string{
		"/app", "/opt/kaiyang", "/root", "/run/kaiyang",
		"/run/docker.sock", "/var/run/docker.sock", "/var/lib/docker",
	} {
		if argsContain(args, forbidden) {
			t.Fatalf("不得挂载敏感路径 %s: %#v", forbidden, args)
		}
	}
	for _, a := range args {
		if strings.Contains(a, "docker.sock") {
			t.Fatalf("参数中不得出现 docker.sock: %q", a)
		}
	}
}

func TestBwrapArgsReadOnlyMounts(t *testing.T) {
	extra := t.TempDir()
	args := buildBwrapArgs("echo hi", "", []string{extra, extra, ""})

	count := 0
	for i := 0; i+2 < len(args); i++ {
		if args[i] == "--ro-bind" && args[i+1] == extra && args[i+2] == extra {
			count++
		}
	}
	if count != 1 {
		t.Fatalf("额外只读挂载应去重后出现一次，实际 %d 次: %#v", count, args)
	}

	// 不存在的路径应跳过。
	missing := filepath.Join(t.TempDir(), "does-not-exist")
	args = buildBwrapArgs("echo hi", "", []string{missing})
	if argsContain(args, missing) {
		t.Fatalf("不存在的只读路径不应挂载: %#v", args)
	}
}

func TestBwrapArgsSkipsForbiddenReadOnly(t *testing.T) {
	args := buildBwrapArgs("echo hi", "", []string{
		"/root", "/root/.ssh", "/app", "/app/tasks",
		"/opt", "/opt/kaiyang", "/run/kaiyang",
		"/var/run/docker.sock", "/",
	})
	for _, forbidden := range []string{
		"/root", "/root/.ssh", "/app", "/app/tasks", "/opt",
		"/opt/kaiyang", "/run/kaiyang", "/var/run/docker.sock", "/",
	} {
		if argsContain(args, forbidden) {
			t.Fatalf("敏感只读挂载 %s 不应出现: %#v", forbidden, args)
		}
	}
}

func TestBwrapArgsSystemReadOnlyWhenPresent(t *testing.T) {
	if !pathExists("/usr") {
		t.Skip("/usr 不存在")
	}
	args := buildBwrapArgs("echo hi", "", nil)
	if !containsSeq(args, "--ro-bind", "/usr", "/usr") {
		t.Fatalf("应挂载 /usr: %#v", args)
	}
}

func TestMountForbidden(t *testing.T) {
	tests := []struct {
		path string
		want bool
	}{
		{"/", true},
		{"/root", true},
		{"/root/.ssh", true},
		{"/app", true},
		{"/app/tasks", true},
		{"/opt", true}, // /opt 是 /opt/kaiyang 的祖先
		{"/opt/kaiyang", true},
		{"/opt/kaiyang/data/tasks", true},
		{"/opt/SecLists", false},
		{"/etc/ssl", false},
		{"/tmp", false},
		{"/run/kaiyang", true},
		{"/var/run/docker.sock", true},
		{"/var/lib/docker", true},
		{"/usr/share/wordlists", false},
	}
	for _, tt := range tests {
		if got := mountForbidden(tt.path); got != tt.want {
			t.Errorf("mountForbidden(%q) = %v, want %v", tt.path, got, tt.want)
		}
	}
}

func TestValidateTaskDir(t *testing.T) {
	root := t.TempDir()
	inside := filepath.Join(root, "task")
	if err := os.MkdirAll(inside, 0o755); err != nil {
		t.Fatal(err)
	}
	outside := t.TempDir()

	if err := validateTaskDir(root, inside); err != nil {
		t.Fatalf("TaskRoot 内目录应通过: %v", err)
	}
	if err := validateTaskDir(root, root); err != nil {
		t.Fatalf("TaskRoot 自身应通过: %v", err)
	}
	if err := validateTaskDir(root, outside); err == nil {
		t.Fatal("TaskRoot 外目录应被拒绝")
	}
	if err := validateTaskDir("", "/anywhere"); err != nil {
		t.Fatalf("TaskRoot 为空时不应限制路径: %v", err)
	}

	// 系统目录不能作为可写绑定源；但默认 TaskRoot 的子目录必须放行。
	for _, dir := range []string{"/", "/tmp", "/etc", "/usr/bin", "/root", "/app"} {
		if err := validateTaskDir("", dir); err == nil {
			t.Fatalf("系统目录 %q 应被拒绝", dir)
		}
	}
	if err := validateTaskDir("", "/opt/kaiyang/data/tasks/task-1"); err != nil {
		t.Fatalf("默认 TaskRoot 的子目录应放行: %v", err)
	}
}

func TestValidateTaskDirSymlinkEscape(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("Windows 创建符号链接可能要求额外权限")
	}
	root := t.TempDir()
	outside := t.TempDir()
	link := filepath.Join(root, "escape")
	if err := os.Symlink(outside, link); err != nil {
		t.Skipf("无法创建符号链接: %v", err)
	}
	if err := validateTaskDir(root, link); err == nil {
		t.Fatal("指向 TaskRoot 外的符号链接应被拒绝")
	}
}

func TestBwrapArgsNoNetworkIsolation(t *testing.T) {
	args := buildBwrapArgs("sqlmap -u http://example.com", "/opt/kaiyang/data/tasks/t", nil)
	if argsContain(args, "--unshare-net") {
		t.Fatal("sqlmap/nuclei 需要网络，禁止 --unshare-net")
	}
}
