// reverse_test.go：penelope handler 的纯函数/协议/适配器测试。
//
// 测试名统一带 Penelope/Reverse，便于 CI 定向执行：
//
//	go test ./server/ -run 'Reverse|Penelope' -count=1
//
// 不依赖数据库：会话登记路径（SyncSessions→store.Create）不在这里跑，避免
// 让单测变成 PG 集成测试。E2E 需要真实 python3 + 受支持版本的 penelope.py，
// 缺任一条件即 t.Skip 并打印原因——不把环境缺失伪装成通过。
package server

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/3169417664/kaiyang/session"
)

var _ session.Session = (*reverseShell)(nil)

func TestPenelopeParseSessions(t *testing.T) {
	got, err := parsePenSessions(`{"sessions":[{"id":1,"name":"s1","ip":"10.0.0.5","port":4444,"OS":"linux","user":"root"},{"id":2,"name":"s2","ip":"10.0.0.6","port":4445,"OS":"windows"}]}`)
	if err != nil {
		t.Fatalf("unexpected err: %v", err)
	}
	if len(got) != 2 || got[0].ID != 1 || got[1].IP != "10.0.0.6" || got[1].OS != "windows" {
		t.Fatalf("parse mismatch: %+v", got)
	}
	// 空列表必须解析成空，而不是报错（handler 还没收到回连是常态）。
	empty, err := parsePenSessions(`{"sessions":[]}`)
	if err != nil || len(empty) != 0 {
		t.Fatalf("empty list: %v %+v", err, empty)
	}
	if _, err := parsePenSessions(`not-json`); err == nil {
		t.Fatal("非法 JSON 应报错（否则会把协议故障当成 0 会话，误标 dead）")
	}
}

func TestPenelopeParseInfo(t *testing.T) {
	ps, err := parsePenInfo(`{"id":7,"name":"S1","ip":"1.2.3.4","port":9001,"OS":"linux","user":"www-data","system":"linux","arch":"x86_64","cwd":"/var/www"}`)
	if err != nil {
		t.Fatalf("unexpected err: %v", err)
	}
	if ps.ID != 7 || ps.User != "www-data" || ps.System != "linux" || ps.CWD != "/var/www" {
		t.Fatalf("parse mismatch: %+v", ps)
	}
}

func TestPenelopeParseExecOutput(t *testing.T) {
	out, err := parseExecOutput(`{"output":"uid=0(root)\n"}`)
	if err != nil || out != "uid=0(root)\n" {
		t.Fatalf("output parse: %q %v", out, err)
	}
	if _, err := parseExecOutput(`{"error":"session is not interactive"}`); err == nil ||
		!strings.Contains(err.Error(), "not interactive") {
		t.Fatalf("error field 必须上抛为错误，got %v", err)
	}
	if _, err := parseExecOutput(`[]`); err == nil {
		t.Fatal("非法结构应报错")
	}
}

func TestPenelopeParseStringList(t *testing.T) {
	got, err := parseStringList("downloaded", `{"downloaded":["/root/.penelope/sessions/S1/downloads/etc_passwd"]}`)
	if err != nil || len(got) != 1 || !strings.HasSuffix(got[0], "etc_passwd") {
		t.Fatalf("parse: %+v %v", got, err)
	}
	if _, err := parseStringList("uploaded", `{"downloaded":[]}`); err == nil {
		t.Fatal("缺键应报错（不能把未知响应当成功）")
	}
}

func TestPenelopeSplitRemotePath(t *testing.T) {
	cases := []struct{ in, dir, base string }{
		{"/tmp/payload.sh", "/tmp", "payload.sh"},
		{"/payload.sh", "/", "payload.sh"},
		{"payload.sh", "", "payload.sh"},
		{"  /a/b/c  ", "/a/b", "c"},
	}
	for _, c := range cases {
		d, b := splitRemotePath(c.in)
		if d != c.dir || b != c.base {
			t.Fatalf("splitRemotePath(%q) = (%q,%q), want (%q,%q)", c.in, d, b, c.dir, c.base)
		}
	}
}

func TestPenelopeDiffSessions(t *testing.T) {
	known := map[int]int64{1: 101, 2: 102, 3: 103}
	newIDs, dead := diffPenSessions([]int{2, 3, 4}, known)
	if len(newIDs) != 1 || newIDs[0] != 4 {
		t.Fatalf("newIDs = %v, want [4]", newIDs)
	}
	if len(dead) != 1 || dead[1] != 101 {
		t.Fatalf("dead = %v, want {1:101}", dead)
	}
	// 全部消失：所有已知映射都要进 dead（进程退出/目标断线的核心诚实语义）。
	_, allDead := diffPenSessions(nil, known)
	if len(allDead) != 3 {
		t.Fatalf("allDead = %v, want 3 entries", allDead)
	}
}

func TestReversePayloads(t *testing.T) {
	p := reversePayloads("203.0.113.9", 4444)
	for _, k := range []string{"bash", "python", "nc"} {
		if !strings.Contains(p[k], "203.0.113.9") || !strings.Contains(p[k], "4444") {
			t.Fatalf("%s payload 缺 host/port: %q", k, p[k])
		}
	}
}

// 未安装 penelope：错误必须给出预期路径与补救办法，而不是只报「启动失败」。
func TestPenelopeMissingScriptError(t *testing.T) {
	t.Setenv("KAIYANG_PENELOPE_PATH", "")
	h := newPenelopeHandler(context.Background(), t.TempDir(), nil, nil, nil)
	err := h.ensure(context.Background(), 4444, "127.0.0.1", 0, 0)
	if err == nil {
		t.Fatal("penelope 不存在时 ensure 应报错")
	}
	if !strings.Contains(err.Error(), "penelope 未安装") || !strings.Contains(err.Error(), h.binPath) {
		t.Fatalf("错误应含「penelope 未安装」与预期路径 %s，got: %v", h.binPath, err)
	}
	if h.isRunning() {
		t.Fatal("启动失败后 running 必须为 false（不装活）")
	}
}

// 通道探测：http / socket / 都不支持，三种形态各归其位。
// 这是本功能可用性的前提——随包的 penelope 0.21 只有 socket，一旦判错，
// 要么拉起即失败，要么用错传输层永远连不上。
func TestPenelopeMCPMode(t *testing.T) {
	// 用 Go 原始字符串（反引号）写样例：脚本内容是纯文本，不必转义换行。
	cases := []struct {
		name string
		src  string
		want string
		bad  bool
	}{
		{"http", `x = 1  # --mcp-host / --mcp-port`, "http", false},
		{"socket", `def _mcp_socket_server():
	pass`, "socket", false},
		{"socket-by-path", `sock_path = os.path.expanduser("~/.penelope/mcp.sock")`, "socket", false},
		{"none", `__version__ = '0.1'
print('hi')`, "", true},
	}
	for _, c := range cases {
		dir := t.TempDir()
		path := filepath.Join(dir, "penelope.py")
		if err := os.WriteFile(path, []byte(c.src), 0o644); err != nil {
			t.Fatal(err)
		}
		got, err := penelopeMCPMode(path)
		if c.bad {
			if err == nil || !strings.Contains(err.Error(), "既没有") {
				t.Errorf("%s: 应报两条通道都不支持，got %q / %v", c.name, got, err)
			}
			continue
		}
		if err != nil || got != c.want {
			t.Errorf("%s: 期望 %q，got %q / %v", c.name, c.want, got, err)
		}
	}
}

// 单例 handler：已运行时换端口必须报「当前状态」，不能悄悄另起一个。
func TestPenelopeSingletonPortMismatch(t *testing.T) {
	t.Setenv("KAIYANG_PENELOPE_PATH", "")
	h := newPenelopeHandler(context.Background(), t.TempDir(), nil, nil, nil)
	h.running = true
	h.listenPort = 4444
	h.listenIface = "127.0.0.1"
	err := h.ensure(context.Background(), 5555, "127.0.0.1", 1, 0)
	if err == nil {
		t.Fatal("端口不一致应报错")
	}
	if !strings.Contains(err.Error(), "单例") || !strings.Contains(err.Error(), "127.0.0.1:4444") {
		t.Fatalf("错误应说明单例限制与当前监听地址，got: %v", err)
	}
}

// 最小 MCP 客户端：握手、Bearer 头、内容拼接、isError 识别。
func TestPenelopeMCPClient(t *testing.T) {
	var sawInit, sawNotif bool
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer test-token" {
			t.Errorf("缺 Bearer token: %q", r.Header.Get("Authorization"))
			http.Error(w, "unauthorized", http.StatusUnauthorized)
			return
		}
		var req penRPCRequest
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			t.Errorf("bad body: %v", err)
			return
		}
		switch req.Method {
		case "initialize":
			sawInit = true
			w.Header().Set("Content-Type", "application/json")
			_, _ = w.Write([]byte(`{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-06-18"}}`))
		case "notifications/initialized":
			sawNotif = true
			w.WriteHeader(http.StatusAccepted)
		case "tools/call":
			args, _ := req.Params.(map[string]any)
			name, _ := args["name"].(string)
			w.Header().Set("Content-Type", "application/json")
			switch name {
			case "list_sessions":
				_, _ = w.Write([]byte(`{"jsonrpc":"2.0","id":2,"result":{"content":[{"type":"text","text":"{\"sessions\":[]}"}]}}`))
			case "exec_in_session":
				_, _ = w.Write([]byte(`{"jsonrpc":"2.0","id":3,"result":{"content":[{"type":"text","text":"boom"}],"isError":true}}`))
			default:
				w.WriteHeader(http.StatusBadRequest)
			}
		default:
			w.WriteHeader(http.StatusNotFound)
		}
	}))
	defer srv.Close()

	c := newPenMCPClient(srv.URL+"/", "test-token")
	if err := c.initialize(context.Background()); err != nil {
		t.Fatalf("initialize: %v", err)
	}
	if !sawInit || !sawNotif {
		t.Fatalf("握手不完整 init=%v notif=%v", sawInit, sawNotif)
	}
	out, err := c.Call(context.Background(), "list_sessions", map[string]any{})
	if err != nil || !strings.Contains(out, "sessions") {
		t.Fatalf("list_sessions: %q %v", out, err)
	}
	_, err = c.Call(context.Background(), "exec_in_session", map[string]any{"session_id": 1, "command": "id"})
	var te *penToolError
	if !errors.As(err, &te) {
		t.Fatalf("isError 必须映射为 *penToolError（避免 mcpCall 重试导致命令重复执行），got %T %v", err, err)
	}
}

// fakeCaller 记录调用并返回预置 text，用于验证 reverseShell 的协议映射。
type fakeCaller struct {
	t     *testing.T
	calls []string
	args  []map[string]any
	reply func(tool string, args map[string]any) (string, error)
}

func (f *fakeCaller) Call(_ context.Context, tool string, args any) (string, error) {
	f.calls = append(f.calls, tool)
	m, _ := args.(map[string]any)
	f.args = append(f.args, m)
	return f.reply(tool, m)
}

func TestReverseShellExec(t *testing.T) {
	fc := &fakeCaller{t: t, reply: func(string, map[string]any) (string, error) {
		return `{"output":"uid=0(root)\n"}`, nil
	}}
	sh := &reverseShell{id: 9, penID: 3, caller: fc}
	stdout, stderr, err := sh.Exec(context.Background(), "id", 5*time.Second)
	if err != nil {
		t.Fatalf("exec: %v", err)
	}
	if stdout != "uid=0(root)\n" || stderr != "" {
		t.Fatalf("stdout=%q stderr=%q", stdout, stderr)
	}
	if len(fc.calls) != 1 || fc.calls[0] != "exec_in_session" {
		t.Fatalf("calls = %v", fc.calls)
	}
	if fc.args[0]["session_id"] != 3 || fc.args[0]["command"] != "id" {
		t.Fatalf("args = %v", fc.args[0])
	}
	if sh.ID() != 9 || sh.Kind() != "reverse" {
		t.Fatalf("ID/Kind = %d/%q", sh.ID(), sh.Kind())
	}
}

func TestReverseShellTestSentinel(t *testing.T) {
	var sentinel string
	fc := &fakeCaller{t: t, reply: func(_ string, args map[string]any) (string, error) {
		cmd, _ := args["command"].(string)
		sentinel = strings.TrimPrefix(cmd, "echo ")
		b, _ := json.Marshal(map[string]string{"output": sentinel + "\n"})
		return string(b), nil
	}}
	sh := &reverseShell{id: 1, penID: 1, caller: fc}
	if err := sh.Test(context.Background()); err != nil {
		t.Fatalf("test: %v", err)
	}
	if !strings.HasPrefix(sentinel, "kaiyang_pen_") {
		t.Fatalf("哨兵格式异常: %q", sentinel)
	}

	fc.reply = func(string, map[string]any) (string, error) {
		return `{"output":"unrelated"}`, nil
	}
	if err := sh.Test(context.Background()); err == nil {
		t.Fatal("哨兵未回显时必须报错（不能把丢包/劫持当成功）")
	}
}

func TestReverseShellReadFile(t *testing.T) {
	// penelope 把下载文件放在 <HOME>/.penelope/sessions/<name>/downloads/ 下；
	// 这里按真实布局构造，验证「允许目录内的路径可读」。
	home := t.TempDir()
	dir := filepath.Join(home, ".penelope", "sessions", "s1", "downloads")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	local := filepath.Join(dir, "etc_passwd")
	if err := os.WriteFile(local, []byte("root:x:0:0\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	body, _ := json.Marshal(map[string][]string{"downloaded": {local}})
	fc := &fakeCaller{t: t, reply: func(string, map[string]any) (string, error) { return string(body), nil }}
	sh := &reverseShell{id: 1, penID: 5, homeDir: home, caller: fc}
	data, err := sh.ReadFile(context.Background(), "/etc/passwd")
	if err != nil || string(data) != "root:x:0:0\n" {
		t.Fatalf("read: %q %v", data, err)
	}
	if fc.args[0]["remote_path"] != "/etc/passwd" {
		t.Fatalf("args = %v", fc.args[0])
	}
}

// 路径注入：penelope 返回目录外的路径必须拒绝读取（CodeQL go/path-injection）。
func TestReverseShellReadFileRejectsForeignPath(t *testing.T) {
	home := t.TempDir()
	outside := filepath.Join(t.TempDir(), "secret")
	if err := os.WriteFile(outside, []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	body, _ := json.Marshal(map[string][]string{"downloaded": {outside}})
	fc := &fakeCaller{t: t, reply: func(string, map[string]any) (string, error) { return string(body), nil }}
	sh := &reverseShell{id: 1, penID: 5, homeDir: home, caller: fc}
	if _, err := sh.ReadFile(context.Background(), "/etc/passwd"); err == nil {
		t.Fatal("目录外路径必须被拒绝")
	}
}

// 写文件：文件名含路径分隔符必须拒绝（否则 Join 可被 ../ 穿透）。
func TestReverseShellWriteFileRejectsTraversal(t *testing.T) {
	fc := &fakeCaller{t: t, reply: func(string, map[string]any) (string, error) {
		return `{"uploaded":["/tmp/x"]}`, nil
	}}
	sh := &reverseShell{id: 1, penID: 5, caller: fc}
	// splitRemotePath 取最后一段作文件名，".." 就是能穿透 Join 的形态。
	if err := sh.WriteFile(context.Background(), "/tmp/..", []byte("y")); err == nil {
		t.Fatal("文件名 .. 必须被拒绝")
	}
}

func TestReverseShellWriteFile(t *testing.T) {
	var gotLocal, gotContent, gotRemote any
	fc := &fakeCaller{t: t, reply: func(_ string, args map[string]any) (string, error) {
		gotLocal = args["local_path"]
		gotRemote = args["remote_path"]
		if p, ok := args["local_path"].(string); ok {
			if b, err := os.ReadFile(p); err == nil {
				gotContent = string(b)
			}
		}
		return `{"uploaded":["/tmp/x.sh"]}`, nil
	}}
	sh := &reverseShell{id: 1, penID: 6, caller: fc}
	if err := sh.WriteFile(context.Background(), "/tmp/x.sh", []byte("#!/bin/sh\nid\n")); err != nil {
		t.Fatalf("write: %v", err)
	}
	if gotRemote != "/tmp" {
		t.Fatalf("remote_path 必须是目标目录 /tmp，got %v", gotRemote)
	}
	if !strings.HasSuffix(fmt.Sprint(gotLocal), string(filepath.Separator)+"x.sh") {
		t.Fatalf("本地暂存文件 basename 必须与目标一致，got %v", gotLocal)
	}
	if gotContent != "#!/bin/sh\nid\n" {
		t.Fatalf("本地暂存内容不符: %v", gotContent)
	}
}

func TestReverseShellClose(t *testing.T) {
	fc := &fakeCaller{t: t, reply: func(string, map[string]any) (string, error) { return `{}`, nil }}
	sh := &reverseShell{id: 1, penID: 8, caller: fc}
	if err := sh.Close(context.Background()); err != nil {
		t.Fatalf("close: %v", err)
	}
	if len(fc.calls) != 1 || fc.calls[0] != "kill_session" {
		t.Fatalf("calls = %v", fc.calls)
	}
}

// E2E：真实拉起受支持的 penelope，验证 MCP 握手 + list_sessions。环境缺失即
// Skip（并打印原因），绝不把「机器上没装」当成通过。
func TestPenelopeE2E(t *testing.T) {
	py := findPythonForTest(t)
	pen := strings.TrimSpace(os.Getenv("KAIYANG_PENELOPE_PATH"))
	if pen == "" {
		t.Skip("E2E 跳过：未设置 KAIYANG_PENELOPE_PATH（需要一个支持 --mcp-host/--mcp-port 的 penelope.py）")
	}
	if _, err := os.Stat(pen); err != nil {
		t.Skipf("E2E 跳过：penelope.py 不存在（%v）", err)
	}
	// 两条通道都支持：HTTP（--mcp-host）与 0.21+ 的 Unix socket。任一可用即跑。
	if mode, err := penelopeMCPMode(pen); err != nil {
		t.Skipf("E2E 跳过：该 penelope.py 两条 MCP 通道都不支持（%v）", err)
	} else {
		t.Logf("E2E 使用 MCP 通道: %s", mode)
	}

	ctx, cancel := context.WithTimeout(context.Background(), 40*time.Second)
	defer cancel()
	t.Setenv("KAIYANG_PENELOPE_PYTHON", py)
	h := newPenelopeHandler(ctx, t.TempDir(), nil, nil, nil)
	h.binPath = pen
	port, err := freeLoopbackPort()
	if err != nil {
		t.Fatal(err)
	}
	if err := h.ensure(ctx, port, "127.0.0.1", 0, 0); err != nil {
		t.Fatalf("拉起真实 penelope 失败: %v", err)
	}
	defer h.close()

	n, err := h.SyncSessions(ctx)
	if err != nil {
		t.Fatalf("同步空会话失败: %v", err)
	}
	if n != 0 {
		t.Fatalf("刚启动不应有会话，got %d", n)
	}
	if !h.isRunning() {
		t.Fatal("handler 应为 running")
	}
}

func findPythonForTest(t *testing.T) string {
	t.Helper()
	for _, cand := range []string{"python3", "python"} {
		if p, err := exec.LookPath(cand); err == nil {
			return p
		}
	}
	t.Skip("E2E 跳过：找不到 python3/python")
	return ""
}
