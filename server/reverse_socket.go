package server

// penelope 0.21+ 的 MCP 通道是 Unix socket，不是 HTTP。
//
// 为什么要兼容两条通道：ARTEX（老魏二开）那版 reverse.go 是按「penelope 支持
// `--mcp --mcp-host --mcp-port --mcp-token`」写的，但随包分发的 penelope 0.21.0
// 根本没有这些参数——它启动后无条件在 `$HOME/.penelope/mcp.sock` 上起一个
// 简单的「一行 JSON 请求 / 一行 JSON 响应」服务（见 penelope.py 的
// `_mcp_socket_server`）。只认 HTTP 就等于这功能装上去跑不起来，所以这里补上
// socket 通道，并把两种通道统一到同一个 Call 接口。
//
// 协议差异（必须记住）：
//   - 不是 JSON-RPC：没有 initialize，请求体就是 {"method":"…", …}；
//   - 方法名也不是 MCP 工具名：exec_in_session → "exec"、upload_to_session →
//     "upload"、download_from_session → "download"，其余同名；
//   - 错误在响应里的 "error" 字段，HTTP 状态码不存在。

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"strings"
	"time"
)

// penSockClient 是 socket 通道的 Call 实现（满足 penCaller）。
type penSockClient struct {
	path string
}

func newPenSockClient(path string) *penSockClient { return &penSockClient{path: path} }

// sockRequest 是 socket 通道的一次请求/响应。
type sockRequest map[string]any

// Call 把 MCP 工具名翻译成 socket 方法名后执行。
func (c *penSockClient) Call(ctx context.Context, tool string, args any) (string, error) {
	req := sockRequest{}
	if m, ok := args.(map[string]any); ok {
		for k, v := range m {
			req[k] = v
		}
	}
	switch tool {
	case "list_sessions":
		req["method"] = "list_sessions"
	case "get_session_info":
		req["method"] = "get_session_info"
	case "exec_in_session":
		req["method"] = "exec"
		// penelope 的 socket 侧读 "command"
		if v, ok := req["command"]; !ok || v == "" {
			return "", &penToolError{msg: "exec_in_session 缺少 command"}
		}
	case "kill_session":
		req["method"] = "kill_session"
	case "upload_to_session":
		req["method"] = "upload"
	case "download_from_session":
		req["method"] = "download"
	default:
		return "", fmt.Errorf("penelope socket 通道不支持工具 %q", tool)
	}

	body, err := c.roundTrip(ctx, req)
	if err != nil {
		return "", err
	}
	// 与 HTTP 通道保持一致：错误也是「字符串结果」，由上层解析报出。
	return body, nil
}

// roundTrip 发一行 JSON、读一行 JSON。
func (c *penSockClient) roundTrip(ctx context.Context, req sockRequest) (string, error) {
	payload, err := json.Marshal(req)
	if err != nil {
		return "", err
	}
	d := net.Dialer{Timeout: 5 * time.Second}
	conn, err := d.DialContext(ctx, "unix", c.path)
	if err != nil {
		return "", fmt.Errorf("连接 penelope socket 失败（%s）: %w", c.path, err)
	}
	defer conn.Close()

	if dl, ok := ctx.Deadline(); ok {
		_ = conn.SetDeadline(dl)
	} else {
		_ = conn.SetDeadline(time.Now().Add(30 * time.Second))
	}
	if _, err := conn.Write(append(payload, '\n')); err != nil {
		return "", fmt.Errorf("写入 penelope socket 失败: %w", err)
	}
	// 响应以换行结束；读满一行即止（大输出可能分多个 TCP 段，循环读）。
	var buf bytes.Buffer
	tmp := make([]byte, 32<<10)
	for {
		n, rerr := conn.Read(tmp)
		if n > 0 {
			buf.Write(tmp[:n])
			if bytes.IndexByte(buf.Bytes(), '\n') >= 0 {
				break
			}
			if buf.Len() > 16<<20 {
				return "", errors.New("penelope socket 响应超过 16MB，疑似协议不匹配")
			}
		}
		if rerr != nil {
			if rerr == io.EOF && buf.Len() > 0 {
				break
			}
			return "", fmt.Errorf("读取 penelope socket 响应失败: %w", rerr)
		}
	}
	out := strings.TrimSpace(buf.String())
	if out == "" {
		return "", errors.New("penelope socket 返回空响应")
	}
	// 内容是 JSON 文本，直接交给上层解析（parsePenSessions 等）。
	return out, nil
}

// pingSock 判断 socket 是否已就绪（文件存在 + 能连上 + 能拿到 list_sessions）。
func (c *penSockClient) ping(ctx context.Context) error {
	out, err := c.Call(ctx, "list_sessions", nil)
	if err != nil {
		return err
	}
	if !json.Valid([]byte(out)) {
		return fmt.Errorf("penelope socket 返回非 JSON: %s", clip(out, 120))
	}
	return nil
}

func clip(s string, n int) string {
	if len(s) <= n {
		return s
	}
	return s[:n] + "…"
}
