package sandbox

import (
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

const probeTimeout = 20 * time.Second

// defaultReadOnlyPaths 是沙箱内默认可用的系统路径。
// 只挂载宿主上的实际路径；不存在的条目跳过。
var defaultReadOnlyPaths = []string{
	"/usr",
	"/bin",
	"/sbin",
	"/lib",
	"/lib64",
	"/etc/ssl",
	"/etc/alternatives",
	"/etc/passwd",
	"/etc/group",
	"/etc/resolv.conf",
	"/etc/hosts",
	"/etc/nsswitch.conf",
	"/etc/services",
	"/etc/protocols",
	"/etc/localtime",
}

// resolveBwrapPath 解析 bwrap 可执行文件。空值走 LookPath；裸名字也走 LookPath；
// 显式路径则做存在性检查，便于 Status 在 Probe 之前给出准确结论。
func resolveBwrapPath(p string) (string, error) {
	p = strings.TrimSpace(p)
	if p == "" {
		path, err := exec.LookPath("bwrap")
		if err != nil {
			return "", fmt.Errorf("PATH 中找不到 bwrap: %w", err)
		}
		return path, nil
	}

	if !strings.ContainsAny(p, `/\`) {
		path, err := exec.LookPath(p)
		if err != nil {
			return p, fmt.Errorf("PATH 中找不到 %q: %w", p, err)
		}
		return path, nil
	}

	info, err := os.Stat(p)
	if err != nil {
		return p, fmt.Errorf("bwrap 路径不可用: %w", err)
	}
	if info.IsDir() {
		return p, fmt.Errorf("bwrap 路径 %q 是目录", p)
	}
	return p, nil
}

// runProbe 在调用方持有 Runner.mu 时执行，结果由 ensureBwrap 缓存。
func (r *Runner) runProbe(ctx context.Context) error {
	if r.pathErr != nil {
		return fmt.Errorf("bubblewrap 不可用: %w", r.pathErr)
	}
	if r.bwrapPath == "" {
		return errors.New("bubblewrap 未找到")
	}

	if _, ok := ctx.Deadline(); !ok {
		var cancel context.CancelFunc
		ctx, cancel = context.WithTimeout(ctx, probeTimeout)
		defer cancel()
	}

	out, err := exec.CommandContext(ctx, r.bwrapPath, probeArgs()...).CombinedOutput()
	if err != nil {
		msg := strings.TrimSpace(string(out))
		if len(msg) > 2048 {
			msg = msg[:2048] + "..."
		}
		if msg != "" {
			return fmt.Errorf("bwrap 自检失败（mount/user namespace 不可用）: %w: %s", err, msg)
		}
		return fmt.Errorf("bwrap 自检失败（mount/user namespace 不可用）: %w", err)
	}
	return nil
}

// probeArgs 是最小自检命令：只验证 user/mount/pid 等 namespace 能否建立，
// 以及能否在沙箱里执行一个真实二进制。不访问网络。
func probeArgs() []string {
	args := []string{
		"--die-with-parent",
		"--new-session",
		"--unshare-user",
		"--unshare-pid",
		"--unshare-ipc",
		"--unshare-uts",
		"--unshare-cgroup",
		"--cap-drop", "ALL",
	}
	seen := make(map[string]bool)
	for _, p := range []string{"/usr", "/bin", "/sbin", "/lib", "/lib64"} {
		if !pathExists(p) || seen[p] {
			continue
		}
		seen[p] = true
		args = append(args, "--ro-bind", p, p)
	}
	args = append(args, "--proc", "/proc", "--dev", "/dev")

	for _, bin := range []string{"/bin/true", "/usr/bin/true"} {
		if pathExists(bin) {
			return append(args, bin)
		}
	}
	for _, sh := range []string{"/bin/sh", "/usr/bin/sh"} {
		if pathExists(sh) {
			return append(args, sh, "-c", "true")
		}
	}
	// 没有任何可用二进制时仍然返回，让 bwrap 自己报出可诊断的错误。
	return append(args, "/bin/true")
}

// bwrapArgs 便于测试直接检查参数；生产路径使用 buildBwrapArgs + 配置快照。
func (r *Runner) bwrapArgs(command, dir string) []string {
	cfg := r.currentConfig()
	return buildBwrapArgs(command, dir, cfg.ReadOnly)
}

// buildBwrapArgs 构造一次性的 bubblewrap 命令。
//
// 关键取舍：
//   - 不传 --unshare-net：保留目标网络能力（sqlmap/nuclei 需要）；
//   - 先挂系统只读路径，再建 /tmp /home /run tmpfs，最后 bind 任务目录，
//     这样任务目录即使位于 /tmp、/home、/run 之下也不会被 tmpfs 覆盖；
//   - 不挂 /app、/opt/kaiyang、/root、/run/kaiyang、docker.sock。
func buildBwrapArgs(command, dir string, extraReadOnly []string) []string {
	args := []string{
		"--die-with-parent",
		"--new-session",
		"--unshare-user",
		"--unshare-pid",
		"--unshare-ipc",
		"--unshare-uts",
		"--unshare-cgroup",
	}

	seen := make(map[string]bool)
	addReadOnly := func(p string) {
		p = strings.TrimSpace(p)
		if p == "" {
			return
		}
		p = filepath.Clean(p)
		if seen[p] || mountForbidden(p) || !pathExists(p) {
			return
		}
		seen[p] = true
		args = append(args, "--ro-bind", p, p)
	}

	// 系统只读路径先挂，保证 /etc/resolv.conf 这类指向 /run/... 的符号链接
	// 在 /run 变成 tmpfs 之前仍能解析。
	for _, p := range defaultReadOnlyPaths {
		addReadOnly(p)
	}

	args = append(args,
		"--tmpfs", "/tmp",
		"--tmpfs", "/home",
		"--dir", "/home/sandbox",
		"--tmpfs", "/run",
		"--proc", "/proc",
		"--dev", "/dev",
		"--tmpfs", "/dev/shm",
	)

	// 额外只读挂载放在 tmpfs 之后，避免 /tmp、/home、/run 下的条目被覆盖。
	for _, p := range extraReadOnly {
		addReadOnly(p)
	}

	if dir != "" {
		args = append(args, "--bind", dir, dir, "--chdir", dir)
	}

	args = append(args,
		"--cap-drop", "ALL",
		"--",
		"/bin/bash", "-c", command,
	)
	return args
}

func pathExists(p string) bool {
	_, err := os.Stat(p)
	return err == nil
}

// mountForbidden 拒绝把敏感路径或敏感路径的祖先挂进沙箱。
// 例如 /root、/app、/opt/kaiyang、docker.sock；以及 /opt（因为其下有 /opt/kaiyang）。
func mountForbidden(clean string) bool {
	clean = filepath.ToSlash(filepath.Clean(clean))
	if clean == "/" {
		return true
	}
	// 明确的“只读、无密钥”平台子目录允许挂载；父目录（/app、/opt/kaiyang）
	// 仍然禁止，避免把 jwt.key/vault.key/config.json 带进沙箱。
	for _, p := range []string{
		"/app/skills", "/app/nuclei-templates", "/app/sandbox-bin",
		"/app/data/sandbox-bin", "/opt/kaiyang/data/sandbox-bin",
		"/opt/kaiyang/skills", "/opt/kaiyang/nuclei-templates", "/opt/kaiyang/sandbox-bin",
	} {
		if clean == p || strings.HasPrefix(clean, p+"/") {
			return false
		}
	}
	forbidden := []string{
		"/app",
		"/opt/kaiyang",
		"/root",
		"/run/kaiyang",
		"/run/docker.sock",
		"/var/run/docker.sock",
		"/var/lib/docker",
		"/proc",
		"/sys",
		"/dev",
	}
	for _, f := range forbidden {
		if clean == f || strings.HasPrefix(clean, f+"/") {
			return true
		}
		// 拒绝敏感路径的祖先（如 /opt 会暴露 /opt/kaiyang）。
		if strings.HasPrefix(f, clean+"/") {
			return true
		}
	}
	return false
}
