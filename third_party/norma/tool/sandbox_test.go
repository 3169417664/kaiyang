package tool

import (
	"context"
	"errors"
	"os/exec"
	"reflect"
	"runtime"
	"testing"
)

// withSandboxHook installs hook for the duration of the test and restores the
// previous global afterwards so no other test observes it.
func withSandboxHook(t *testing.T, hook SandboxCommandFunc) {
	t.Helper()
	prev := SandboxCommand
	SandboxCommand = hook
	t.Cleanup(func() { SandboxCommand = prev })
}

func envHas(env []string, kv string) bool {
	for _, e := range env {
		if e == kv {
			return true
		}
	}
	return false
}

func TestSandboxNilFallsBackToPlatformShell(t *testing.T) {
	withSandboxHook(t, nil)

	dir := t.TempDir()
	cmd, err := shellCommand(context.Background(), "echo hi", dir, []string{"KAIYANG_SANDBOX_TEST=1"})
	if err != nil {
		t.Fatalf("shellCommand: %v", err)
	}

	shell, flags := shellCmd()
	wantArgs := append([]string{shell}, flags...)
	wantArgs = append(wantArgs, "echo hi")
	if !reflect.DeepEqual(cmd.Args, wantArgs) {
		t.Fatalf("Args = %#v, want %#v", cmd.Args, wantArgs)
	}
	if cmd.Dir != dir {
		t.Fatalf("Dir = %q, want %q", cmd.Dir, dir)
	}
	if !envHas(cmd.Env, "KAIYANG_SANDBOX_TEST=1") {
		t.Fatalf("Env does not contain caller override; got %d entries", len(cmd.Env))
	}
	if cmd.Process != nil {
		t.Fatal("shellCommand must not start the process")
	}

	// The stock shell is bash -c on unix; on Windows it is PowerShell, so the
	// exact-binary assertion is only meaningful there.
	if runtime.GOOS != "windows" {
		if shell != "bash" || !reflect.DeepEqual(flags, []string{"-c"}) {
			t.Fatalf("unexpected unix shell: %q %v", shell, flags)
		}
	}
}

func TestSandboxHookReceivesArgsAndOverridesCommand(t *testing.T) {
	dir := t.TempDir()
	custom := exec.Command("sandbox-runner", "--wrap")
	var gotCommand, gotDir string
	var gotEnv []string
	calls := 0
	withSandboxHook(t, func(ctx context.Context, command, d string, env []string) (*exec.Cmd, error) {
		calls++
		gotCommand, gotDir, gotEnv = command, d, env
		if ctx == nil {
			t.Error("hook received a nil context")
		}
		return custom, nil
	})

	cmd, err := shellCommand(context.Background(), "id", dir, []string{"FOO=bar"})
	if err != nil {
		t.Fatalf("shellCommand: %v", err)
	}
	if calls != 1 {
		t.Fatalf("hook called %d times, want 1", calls)
	}
	if cmd != custom {
		t.Fatalf("returned cmd = %p, want hook's %p", cmd, custom)
	}
	if gotCommand != "id" {
		t.Fatalf("hook command = %q, want %q", gotCommand, "id")
	}
	if gotDir != dir {
		t.Fatalf("hook dir = %q, want %q", gotDir, dir)
	}
	if !envHas(gotEnv, "FOO=bar") {
		t.Fatalf("hook env missing caller override; got %d entries", len(gotEnv))
	}
}

func TestSandboxHookErrorPropagates(t *testing.T) {
	sentinel := errors.New("sandbox unavailable")
	withSandboxHook(t, func(context.Context, string, string, []string) (*exec.Cmd, error) {
		return nil, sentinel
	})

	cmd, err := shellCommand(context.Background(), "id", "", nil)
	if !errors.Is(err, sentinel) {
		t.Fatalf("err = %v, want %v", err, sentinel)
	}
	if cmd != nil {
		t.Fatalf("cmd = %v, want nil", cmd)
	}
}

func TestSandboxHookNilCommandRejected(t *testing.T) {
	withSandboxHook(t, func(context.Context, string, string, []string) (*exec.Cmd, error) {
		return nil, nil
	})

	cmd, err := shellCommand(context.Background(), "id", "", nil)
	if err == nil {
		t.Fatal("expected an error for a nil command")
	}
	if cmd != nil {
		t.Fatalf("cmd = %v, want nil", cmd)
	}
}
