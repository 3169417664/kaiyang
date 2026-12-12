// tools_session.go：内网立足点会话工具（移植自 ARTEX 0.4.8，P0 范围）。
//
// 六个工具：session_list / session_get / session_exec / session_read /
// session_write / session_probe。执行/读写/探活都是真实目标操作：
//   - 运行时（server 注入）在执行前校验会话绑定的 task_scope；
//   - exec/write/probe 成功后将结论写回探索图（fact），并锚定会话资产。
//
// 会话的登记/删除走 /api/sessions 管理接口，不交给 agent（避免模型凭空造会话）。
package agent

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	actool "github.com/Autumn-27/norma/tool"
)

// SessionView 是工具层可见的会话元数据（不含任何密钥/口令）。
type SessionView struct {
	ID            int64  `json:"id"`
	TaskID        int64  `json:"task_id"`
	AssetID       int64  `json:"asset_id,omitempty"`
	Name          string `json:"name"`
	Kind          string `json:"kind"`
	URL           string `json:"url"`
	Host          string `json:"host"`
	Platform      string `json:"platform"`
	Status        string `json:"status"`
	HasSecret     bool   `json:"has_secret"`
	LastUsedAt    string `json:"last_used_at,omitempty"`
	LastCheckedAt string `json:"last_checked_at,omitempty"`
	LastError     string `json:"last_error,omitempty"`
}

// SessionExecResult 是一次 exec 的结果。
type SessionExecResult struct {
	SessionID  int64  `json:"session_id"`
	AssetID    int64  `json:"asset_id,omitempty"`
	Stdout     string `json:"stdout"`
	Stderr     string `json:"stderr"`
	DurationMS int64  `json:"duration_ms"`
	TimedOut   bool   `json:"timed_out"`
}

// SessionProbeResult 是一次探活的结果。
type SessionProbeResult struct {
	SessionID int64  `json:"session_id"`
	AssetID   int64  `json:"asset_id,omitempty"`
	Alive     bool   `json:"alive"`
	Status    int    `json:"status"`
	Error     string `json:"error,omitempty"`
}

// SessionRuntime 由 server 实现：负责 DB/Registry/vault 与 task_scope 校验。
// 工具层只做参数校验与结果写回，不直接访问会话驱动。
type SessionRuntime interface {
	ListSessions(ctx context.Context, taskID int64, status string) ([]SessionView, error)
	GetSession(ctx context.Context, id, taskID int64) (*SessionView, error)
	ExecSession(ctx context.Context, id, taskID int64, command string, timeout time.Duration, actor string) (SessionExecResult, error)
	ReadSessionFile(ctx context.Context, id, taskID int64, path string) ([]byte, error)
	WriteSessionFile(ctx context.Context, id, taskID int64, path string, data []byte, actor string) error
	ProbeSession(ctx context.Context, id, taskID int64, actor string) (SessionProbeResult, error)
}

// defaultSessionRuntime 是进程级会话运行时（server 启动时 SetSessionRuntime 注入）。
// builtinToolsByAgent 用 NewToolSet(nil,"") 构造工具目录，拿不到 per-ToolSet 注入，
// 因此必须保留进程级回落。
var defaultSessionRuntime SessionRuntime

// SetSessionRuntime wires the process-wide intranet session runtime (server-injected).
func SetSessionRuntime(rt SessionRuntime) { defaultSessionRuntime = rt }

func (t *ToolSet) sessionRuntime() SessionRuntime {
	if t.sess != nil {
		return t.sess
	}
	return defaultSessionRuntime
}

// sessionFact 把会话操作结论写回探索图并锚定资产。失败不阻断命令结果返回。
func (t *ToolSet) sessionFact(summary, detail, evidence string, assetID int64) bool {
	if t.ts == nil {
		return false
	}
	item := factItem{
		Summary:    summary,
		Detail:     detail,
		Evidence:   evidence,
		Confidence: "observed",
	}
	if assetID > 0 {
		item.AssetIDs = []json.RawMessage{json.RawMessage(strconv.FormatInt(assetID, 10))}
	}
	id, err := t.recordOneFact(item, t.ownerNode)
	if err != nil || id <= 0 {
		return false
	}
	if assetID > 0 {
		t.anchorOwner(assetID)
	}
	return true
}

func clipSessionText(s string, max int) string {
	if max <= 0 {
		max = 32 << 10
	}
	if len(s) <= max {
		return s
	}
	return s[:max] + "\n…[truncated]"
}

func (t *ToolSet) sessionList() actool.CoreTool {
	return readTool(
		"session_list",
		"列出本任务的内网会话（立足点/WebShell 会话）。不返回任何密钥或口令。\n"+
			"status 可选 alive/dead/unknown；worker 只能看当前任务。\n"+
			"拿到 session_id 后用 session_exec/session_read/session_write/session_probe 操作。",
		obj(map[string]any{
			"status": str("可选状态过滤：alive/dead/unknown"),
		}),
		func(_ context.Context, in json.RawMessage) (actool.Result, error) {
			rt := t.sessionRuntime()
			if rt == nil {
				return actool.Errorf("session_list 未启用：会话运行时未初始化"), nil
			}
			if t.taskID <= 0 {
				return actool.Errorf("session_list 需要任务上下文（当前无 task）"), nil
			}
			var a struct {
				Status string `json:"status"`
			}
			if len(in) > 0 {
				if err := json.Unmarshal(in, &a); err != nil {
					return actool.Errorf("invalid input: " + err.Error()), nil
				}
			}
			items, err := rt.ListSessions(context.Background(), t.taskID, a.Status)
			if err != nil {
				return actool.Errorf("列出会话失败: " + err.Error()), nil
			}
			return jsonResult(map[string]any{"count": len(items), "sessions": items})
		},
	)
}

func (t *ToolSet) sessionGet() actool.CoreTool {
	return readTool(
		"session_get",
		"查看单个内网会话详情（类型/URL/平台/最近探活/关联资产）。不返回密钥。",
		obj(map[string]any{
			"session_id": idp("会话 id"),
		}, "session_id"),
		func(_ context.Context, in json.RawMessage) (actool.Result, error) {
			rt := t.sessionRuntime()
			if rt == nil {
				return actool.Errorf("session_get 未启用：会话运行时未初始化"), nil
			}
			if t.taskID <= 0 {
				return actool.Errorf("session_get 需要任务上下文（当前无 task）"), nil
			}
			var a struct {
				SessionID int64 `json:"session_id"`
			}
			if err := json.Unmarshal(in, &a); err != nil {
				return actool.Errorf("invalid input: " + err.Error()), nil
			}
			if a.SessionID <= 0 {
				return actool.Errorf("session_id 必填"), nil
			}
			v, err := rt.GetSession(context.Background(), a.SessionID, t.taskID)
			if err != nil {
				return actool.Errorf("查询会话失败: " + err.Error()), nil
			}
			if v == nil {
				return actool.Errorf(fmt.Sprintf("会话 #%d 不存在或不属于当前任务", a.SessionID)), nil
			}
			return jsonResult(map[string]any{"session": v})
		},
	)
}

func (s *ToolSet) sessionExec() actool.CoreTool {
	return writeTool(
		"session_exec",
		"在本任务的内网会话上执行一条 shell 命令（真实目标操作）。\n"+
			"执行前服务端会校验会话资产仍在 task_scope 内，范围外拒绝。\n"+
			"stdout/stderr 由目标通道返回（WebShell 通常把 stderr 合并进 stdout）。\n"+
			"成功后会写回一条 fact 并锚定会话资产；命令输出不要原样贴进最终报告。",
		obj(map[string]any{
			"session_id":      idp("会话 id（session_list 获取）"),
			"command":         str("要执行的 shell 命令"),
			"timeout_seconds": intp("超时秒数（可选，默认 30，最大 300）"),
		}, "session_id", "command"),
		func(_ context.Context, in json.RawMessage) (actool.Result, error) {
			rt := s.sessionRuntime()
			if rt == nil {
				return actool.Errorf("session_exec 未启用：会话运行时未初始化"), nil
			}
			if s.taskID <= 0 {
				return actool.Errorf("session_exec 需要任务上下文（当前无 task）"), nil
			}
			var a struct {
				SessionID      int64  `json:"session_id"`
				Command        string `json:"command"`
				TimeoutSeconds int    `json:"timeout_seconds"`
			}
			if err := json.Unmarshal(in, &a); err != nil {
				return actool.Errorf("invalid input: " + err.Error()), nil
			}
			if a.SessionID <= 0 {
				return actool.Errorf("session_id 必填"), nil
			}
			if strings.TrimSpace(a.Command) == "" {
				return actool.Errorf("command 不能为空"), nil
			}
			timeout := time.Duration(a.TimeoutSeconds) * time.Second
			if a.TimeoutSeconds <= 0 {
				timeout = 30 * time.Second
			}
			if timeout > 5*time.Minute {
				timeout = 5 * time.Minute
			}
			res, err := rt.ExecSession(context.Background(), a.SessionID, s.taskID, a.Command, timeout, s.worker)
			if err != nil {
				return actool.Errorf("执行失败: " + err.Error()), nil
			}
			written := s.sessionFact(
				fmt.Sprintf("内网会话 #%d 命令执行成功", a.SessionID),
				"命令: "+clipSessionText(a.Command, 1000)+"\n输出: "+clipSessionText(res.Stdout, 4000),
				"session exec #"+strconv.FormatInt(a.SessionID, 10)+": "+sessionFirstLine(res.Stdout),
				res.AssetID,
			)
			return jsonResult(map[string]any{
				"session_id":   res.SessionID,
				"stdout":       clipSessionText(res.Stdout, 32<<10),
				"stderr":       clipSessionText(res.Stderr, 8<<10),
				"duration_ms":  res.DurationMS,
				"timed_out":    res.TimedOut,
				"fact_written": written,
			})
		},
	)
}

func (t *ToolSet) sessionRead() actool.CoreTool {
	return readTool(
		"session_read",
		"读取内网会话目标侧的文件（真实目标操作，服务端校验 task_scope）。\n"+
			"返回 content；非 UTF-8 内容以 content_base64 返回。单次最多回传 64KB，大文件请分段读。",
		obj(map[string]any{
			"session_id": idp("会话 id"),
			"path":       str("目标侧文件绝对路径"),
		}, "session_id", "path"),
		func(_ context.Context, in json.RawMessage) (actool.Result, error) {
			rt := t.sessionRuntime()
			if rt == nil {
				return actool.Errorf("session_read 未启用：会话运行时未初始化"), nil
			}
			if t.taskID <= 0 {
				return actool.Errorf("session_read 需要任务上下文（当前无 task）"), nil
			}
			var a struct {
				SessionID int64  `json:"session_id"`
				Path      string `json:"path"`
			}
			if err := json.Unmarshal(in, &a); err != nil {
				return actool.Errorf("invalid input: " + err.Error()), nil
			}
			if a.SessionID <= 0 || strings.TrimSpace(a.Path) == "" {
				return actool.Errorf("session_id 与 path 均必填"), nil
			}
			data, err := rt.ReadSessionFile(context.Background(), a.SessionID, t.taskID, a.Path)
			if err != nil {
				return actool.Errorf("读取失败: " + err.Error()), nil
			}
			const max = 64 << 10
			cut := data
			truncated := false
			if len(cut) > max {
				cut = cut[:max]
				truncated = true
			}
			out := map[string]any{
				"session_id": a.SessionID,
				"path":       a.Path,
				"size":       len(data),
				"truncated":  truncated,
			}
			if utf8.Valid(cut) {
				out["encoding"] = "utf-8"
				out["content"] = string(cut)
			} else {
				out["encoding"] = "base64"
				out["content_base64"] = base64.StdEncoding.EncodeToString(cut)
			}
			return jsonResult(out)
		},
	)
}

func (t *ToolSet) sessionWrite() actool.CoreTool {
	return writeTool(
		"session_write",
		"向内网会话目标侧写文件（真实目标操作，服务端校验 task_scope）。\n"+
			"data 为文本；二进制/任意字节请用 data_base64（标准 base64）。\n"+
			"成功后写回一条 fact 并锚定会话资产。",
		obj(map[string]any{
			"session_id":  idp("会话 id"),
			"path":        str("目标侧文件绝对路径"),
			"data":        str("文本内容（与 data_base64 二选一）"),
			"data_base64": str("二进制内容的 base64（与 data 二选一，优先）"),
		}, "session_id", "path"),
		func(_ context.Context, in json.RawMessage) (actool.Result, error) {
			rt := t.sessionRuntime()
			if rt == nil {
				return actool.Errorf("session_write 未启用：会话运行时未初始化"), nil
			}
			if t.taskID <= 0 {
				return actool.Errorf("session_write 需要任务上下文（当前无 task）"), nil
			}
			var a struct {
				SessionID int64  `json:"session_id"`
				Path      string `json:"path"`
				Data      string `json:"data"`
				DataB64   string `json:"data_base64"`
			}
			if err := json.Unmarshal(in, &a); err != nil {
				return actool.Errorf("invalid input: " + err.Error()), nil
			}
			if a.SessionID <= 0 || strings.TrimSpace(a.Path) == "" {
				return actool.Errorf("session_id 与 path 均必填"), nil
			}
			var payload []byte
			if strings.TrimSpace(a.DataB64) != "" {
				b, err := base64.StdEncoding.DecodeString(strings.TrimSpace(a.DataB64))
				if err != nil {
					return actool.Errorf("data_base64 解码失败: " + err.Error()), nil
				}
				payload = b
			} else {
				payload = []byte(a.Data)
			}
			if err := rt.WriteSessionFile(context.Background(), a.SessionID, t.taskID, a.Path, payload, t.worker); err != nil {
				return actool.Errorf("写入失败: " + err.Error()), nil
			}
			written := t.sessionFact(
				fmt.Sprintf("向内网会话 #%d 写入文件", a.SessionID),
				"路径: "+a.Path+"，字节数: "+strconv.Itoa(len(payload)),
				"session write #"+strconv.FormatInt(a.SessionID, 10)+": "+a.Path,
				0,
			)
			return jsonResult(map[string]any{
				"session_id":   a.SessionID,
				"path":         a.Path,
				"bytes":        len(payload),
				"fact_written": written,
			})
		},
	)
}

func (t *ToolSet) sessionProbe() actool.CoreTool {
	return writeTool(
		"session_probe",
		"探活指定内网会话（发无害哨兵探针），结果写回 sessions.status。\n"+
			"alive=false 时 error 给出原因（马被删除/WAF 拦截/网络不可达）。",
		obj(map[string]any{
			"session_id": idp("会话 id"),
		}, "session_id"),
		func(_ context.Context, in json.RawMessage) (actool.Result, error) {
			rt := t.sessionRuntime()
			if rt == nil {
				return actool.Errorf("session_probe 未启用：会话运行时未初始化"), nil
			}
			if t.taskID <= 0 {
				return actool.Errorf("session_probe 需要任务上下文（当前无 task）"), nil
			}
			var a struct {
				SessionID int64 `json:"session_id"`
			}
			if err := json.Unmarshal(in, &a); err != nil {
				return actool.Errorf("invalid input: " + err.Error()), nil
			}
			if a.SessionID <= 0 {
				return actool.Errorf("session_id 必填"), nil
			}
			res, err := rt.ProbeSession(context.Background(), a.SessionID, t.taskID, t.worker)
			if err != nil {
				return actool.Errorf("探活失败: " + err.Error()), nil
			}
			if res.Alive {
				t.sessionFact(
					fmt.Sprintf("内网会话 #%d 探活存活", a.SessionID),
					"HTTP 状态/通道探针通过",
					"session probe #"+strconv.FormatInt(a.SessionID, 10)+": alive",
					res.AssetID,
				)
			}
			return jsonResult(res)
		},
	)
}

func sessionFirstLine(s string) string {
	s = strings.TrimSpace(s)
	if i := strings.IndexAny(s, "\r\n"); i >= 0 {
		s = s[:i]
	}
	return clipSessionText(s, 300)
}
