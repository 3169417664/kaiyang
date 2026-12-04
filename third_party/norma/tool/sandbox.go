package tool

import (
	"context"
	"errors"
	"os/exec"
)

// SandboxCommandFunc builds the *exec.Cmd used to run a shell command. It is the
// injection point for hosts that want to route command execution through a
// sandbox (bubblewrap, sandbox-exec, firejail, a remote runner, …).
//
// command is the shell command string, dir is the working directory (empty means
// inherit), and env is the effective environment the process would otherwise
// receive (os.Environ merged with the platform's non-interactive defaults and
// the caller's overrides). The implementation owns the returned command's
// executable, arguments, Dir, and Env; the caller subsequently attaches
// Stdout/Stderr or PTY plumbing and calls Start/Run. It must not start the
// process itself. Returning a nil command with a nil error is treated as an
// error by shellCommand.
type SandboxCommandFunc func(ctx context.Context, command, dir string, env []string) (*exec.Cmd, error)

// SandboxCommand, when non-nil, overrides how shell commands are constructed for
// foreground Bash, background tasks, and interactive PTY sessions. It must be
// installed once during startup, before any command runs; it is read without
// synchronization. Leaving it nil preserves the stock behaviour exactly.
var SandboxCommand SandboxCommandFunc

// shellCommand builds the platform shell invocation for command. When a
// SandboxCommand hook is installed it is delegated to; otherwise it falls back
// to the platform shell (`bash -c`, or PowerShell on Windows) with Dir and Env
// set. The returned command is not started: callers add Stdout/Stderr or PTY
// wiring and then run it.
func shellCommand(ctx context.Context, command, dir string, env []string) (*exec.Cmd, error) {
	effectiveEnv := withEnv(env)
	if SandboxCommand != nil {
		cmd, err := SandboxCommand(ctx, command, dir, effectiveEnv)
		if err != nil {
			return nil, err
		}
		if cmd == nil {
			return nil, errors.New("tool: SandboxCommand returned a nil command")
		}
		return cmd, nil
	}

	shell, flags := shellCmd()
	cmd := exec.CommandContext(ctx, shell, append(flags, command)...)
	cmd.Dir = dir
	cmd.Env = effectiveEnv
	return cmd, nil
}
