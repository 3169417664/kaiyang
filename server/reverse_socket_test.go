package server

import (
	"bufio"
	"context"
	"encoding/json"
	"net"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"
)

// fakePenSocket 起一个假的 penelope socket 服务：按真实 0.21 的协议
// （一行 JSON 请求 → 一行 JSON 响应）应答，用来验证工具名到 socket 方法名
// 的映射、参数透传与错误语义。
func fakePenSocket(t *testing.T, handler func(req map[string]any) map[string]any) string {
	t.Helper()
	if runtime.GOOS == "windows" && !windowsHasAFUnix() {
		t.Skip("当前 Windows 不支持 AF_UNIX")
	}
	dir := t.TempDir()
	path := filepath.Join(dir, "mcp.sock")
	ln, err := net.Listen("unix", path)
	if err != nil {
		t.Skipf("无法创建 unix socket（%v）", err)
	}
	t.Cleanup(func() { _ = ln.Close() })
	go func() {
		for {
			conn, err := ln.Accept()
			if err != nil {
				return
			}
			go func(c net.Conn) {
				defer c.Close()
				line, err := bufio.NewReader(c).ReadBytes('\n')
				if err != nil && len(line) == 0 {
					return
				}
				var req map[string]any
				if err := json.Unmarshal(line, &req); err != nil {
					_, _ = c.Write([]byte(`{"error":"bad json"}` + "\n"))
					return
				}
				b, _ := json.Marshal(handler(req))
				_, _ = c.Write(append(b, '\n'))
			}(conn)
		}
	}()
	return path
}

func windowsHasAFUnix() bool { return true }

func TestPenSockCallMapping(t *testing.T) {
	var seen []map[string]any
	path := fakePenSocket(t, func(req map[string]any) map[string]any {
		seen = append(seen, req)
		switch req["method"] {
		case "list_sessions":
			return map[string]any{"sessions": []any{}}
		case "exec":
			return map[string]any{"output": "uid=0(root)"}
		case "upload":
			return map[string]any{"uploaded": []string{"/tmp/x"}}
		case "download":
			return map[string]any{"downloaded": []string{"/tmp/y"}}
		}
		return map[string]any{"error": "unknown method: " + stringify(req["method"])}
	})
	c := newPenSockClient(path)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	out, err := c.Call(ctx, "list_sessions", nil)
	if err != nil || !strings.Contains(out, "sessions") {
		t.Fatalf("list_sessions: %q / %v", out, err)
	}
	if seen[0]["method"] != "list_sessions" {
		t.Fatalf("method 未透传: %v", seen[0])
	}

	out, err = c.Call(ctx, "exec_in_session", map[string]any{"session_id": 3, "command": "id"})
	if err != nil || !strings.Contains(out, "uid=0") {
		t.Fatalf("exec: %q / %v", out, err)
	}
	if seen[1]["method"] != "exec" || seen[1]["command"] != "id" {
		t.Fatalf("exec 映射/参数不对: %v", seen[1])
	}

	out, err = c.Call(ctx, "upload_to_session", map[string]any{"session_id": 1, "local_path": "/tmp/a"})
	if err != nil || !strings.Contains(out, "uploaded") {
		t.Fatalf("upload: %q / %v", out, err)
	}
	if seen[2]["method"] != "upload" {
		t.Fatalf("upload 映射不对: %v", seen[2])
	}

	out, err = c.Call(ctx, "download_from_session", map[string]any{"session_id": 1, "remote_path": "/etc/passwd"})
	if err != nil || !strings.Contains(out, "downloaded") {
		t.Fatalf("download: %q / %v", out, err)
	}
	if seen[3]["method"] != "download" {
		t.Fatalf("download 映射不对: %v", seen[3])
	}

	// 不认识的工具必须明确拒绝（而不是瞎发一个 method）。
	if _, err := c.Call(ctx, "no_such_tool", nil); err == nil {
		t.Fatal("未知工具应报错")
	}
}

// 连接失败要带路径与原因（操作员据此判断是没起来还是 HOME 不对）。
func TestPenSockDialError(t *testing.T) {
	c := newPenSockClient(filepath.Join(t.TempDir(), "nope.sock"))
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	_, err := c.Call(ctx, "list_sessions", nil)
	if err == nil || !strings.Contains(err.Error(), "连接 penelope socket 失败") {
		t.Fatalf("应报连接失败，got %v", err)
	}
}

func stringify(v any) string {
	b, _ := json.Marshal(v)
	return strings.Trim(string(b), `"`)
}
