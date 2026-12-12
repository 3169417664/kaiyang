// tools_reverse.go：反弹 shell 监听工具（移植自 ARTEX 0.4.8 期 5）。
//
// 工具层只做参数校验，真正的受管 penelope 进程、MCP 桥与会话同步都在
// server 侧（见 server/reverse.go）。这里沿用 tools_vps.go / tools_session.go
// 的进程级 resolver 模式：server 启动时注入实现，工具本身不持有 DB/进程句柄。
//
// reverse_listen 默认只绑 127.0.0.1：penelope 无回连口令，把监听面直接暴露到
// 目标可达网段等于开了一个无认证 shell 接收器。目标直连回连必须显式传 iface。
package agent

import (
	"context"
	"encoding/json"
	"fmt"
	"net"
	"strings"

	actool "github.com/Autumn-27/norma/tool"
)

// ReverseListenRequest 是一次「确保反弹监听存在」的请求。
type ReverseListenRequest struct {
	TaskID int64  `json:"task_id"` // 同步进来的 sessions 行归属任务；必须 > 0
	Port   int    `json:"port"`
	Iface  string `json:"iface"`
}

// ReverseListenResult 是 handler 就绪后的回执（也是给模型的回连材料）。
type ReverseListenResult struct {
	ListenAddr    string            `json:"listen_addr"`
	CallbackHost  string            `json:"callback_host"`
	CallbackAddr  string            `json:"callback_addr"`
	Payloads      map[string]string `json:"payloads"`
	PenelopeLog   string            `json:"penelope_log"`
	ActiveReverse int               `json:"active_reverse"`
	SyncWarning   string            `json:"sync_warning,omitempty"`
	Note          string            `json:"note,omitempty"`
}

// ReverseRunnerFunc 由 server 注入：确保受管 penelope handler 在指定端口监听，
// 并立即对账一次会话。实现在 server/reverse.go（需要进程与 DB 句柄）。
type ReverseRunnerFunc func(ctx context.Context, req ReverseListenRequest) (ReverseListenResult, error)

var reverseRunner ReverseRunnerFunc

// SetReverseRunner 注入反弹监听实现（server 启动时调用）。
func SetReverseRunner(f ReverseRunnerFunc) { reverseRunner = f }

// reverseListen 是 reverse_listen 工具。
func (t *ToolSet) reverseListen() actool.CoreTool {
	return writeTool(
		"reverse_listen",
		"【反弹 shell 监听·受管】确保平台侧 penelope handler 在监听：单例懒起受管进程"+
			"（MCP 仅绑 127.0.0.1 + 随机 Bearer token，自动 PTY 升级，会话日志落盘），"+
			"并返回监听端口与 bash/python/nc 回连 payload。目标回连后 10s 内自动同步进 sessions 台账"+
			"（kind=reverse），随后用 session_exec/session_read/session_write 操作；文件传输依赖 penelope "+
			"自动 PTY 升级，未升级成功的会话会返回明确错误。\n"+
			"【OPSEC】penelope 无回连口令：默认只绑 127.0.0.1（配合隧道/本机回连）；目标直连回连必须"+
			"显式传 iface=0.0.0.0 或网卡 IP——那是有外部暴露面的受管资源，用完及时删除会话。"+
			"penelope 自身不加密（加密走加密马/隧道）。\n"+
			"【诚实语义】会话从 penelope 消失即标 dead，不装活；平台重启后上期 reverse 会话不可恢复"+
			"（活在 penelope 进程内存里），重生=让目标再次回连。\n"+
			"【部署】penelope.py 不随仓库分发：放到 <dataDir>/tools/penelope.py，或设 "+
			"KAIYANG_PENELOPE_PATH 指向它；解释器可用 KAIYANG_PENELOPE_PYTHON 指定（默认 python3）。\n"+
			"【注意】单例 handler 只支持一个监听口；已运行时 port/iface 必须与当前一致。"+
			"Exec 超时只断平台侧等待，penelope 侧命令仍在跑，别发长命令。",
		obj(map[string]any{
			"port":  intp("反弹监听端口（默认 4444；handler 已运行时必须与运行端口一致）"),
			"iface": str("监听网卡 IP（默认 127.0.0.1；目标直连回连传 0.0.0.0 或网卡 IP）"),
		}),
		func(ctx context.Context, in json.RawMessage) (actool.Result, error) {
			if t.taskID <= 0 {
				return actool.Errorf("reverse_listen 需要任务上下文（当前无 task）：同步进来的会话必须归属某个任务"), nil
			}
			var a struct {
				Port  int    `json:"port"`
				Iface string `json:"iface"`
			}
			if len(in) > 0 {
				if err := json.Unmarshal(in, &a); err != nil {
					return actool.Errorf("invalid input: " + err.Error()), nil
				}
			}
			if a.Port <= 0 {
				a.Port = 4444
			}
			if a.Port > 65535 {
				return actool.Errorf(fmt.Sprintf("port 非法：%d", a.Port)), nil
			}
			a.Iface = strings.TrimSpace(a.Iface)
			if a.Iface == "" {
				a.Iface = "127.0.0.1"
			}
			if net.ParseIP(a.Iface) == nil {
				return actool.Errorf("iface 非法（需 IP）: " + a.Iface), nil
			}
			if reverseRunner == nil {
				return actool.Errorf("反弹 shell handler 未启用：数据库/会话子系统未就绪"), nil
			}
			res, err := reverseRunner(ctx, ReverseListenRequest{TaskID: t.taskID, Port: a.Port, Iface: a.Iface})
			if err != nil {
				return actool.Errorf("reverse_listen 失败: " + err.Error()), nil
			}
			return jsonResult(res)
		},
	)
}
