// tools_tunnel.go：多层代理隧道工具（移植自 ARTEX 0.4.8，P1 最小范围）。
//
// 四个工具：tunnel_deploy / tunnel_list / tunnel_probe / tunnel_teardown。
// 部署与回收都是真实目标操作：运行时（server 注入）在落台账前校验
//   - 会话属于本任务（via_session_id → sessions.task_id）；
//   - 会话资产与 portfwd 目标都在 task_scope 内；
//   - 平台端口从端口池分配且真实可绑。
//
// MITM 上游：本版本只把隧道 socks 入口写入 fact 并在报告/工具结果里明确
// TODO（per-task 流量热切换未实现），不改全局出口。
package agent

import (
	"context"
	"encoding/json"
	"fmt"
	"strconv"
	"strings"

	actool "github.com/Autumn-27/norma/tool"
)

// TunnelView 是工具层可见的隧道台账（deploy_params 中的 auth 不返回）。
type TunnelView struct {
	ID           int64  `json:"id"`
	TaskID       int64  `json:"task_id"`
	Kind         string `json:"kind"`
	Adapter      string `json:"adapter"`
	ListenHost   string `json:"listen_host"`
	ListenPort   int    `json:"listen_port"`
	TargetHost   string `json:"target_host,omitempty"`
	TargetPort   int    `json:"target_port,omitempty"`
	ViaSessionID int64  `json:"via_session_id"`
	Entry        string `json:"entry,omitempty"` // 平台回环 socks/转发入口
	State        string `json:"state"`
	Error        string `json:"error,omitempty"`
	CreatedAt    string `json:"created_at,omitempty"`
	ViaAssetID   int64  `json:"via_asset_id,omitempty"`
}

// TunnelProbeResult 是探活结果（含隧道内决定性拨测）。
type TunnelProbeResult struct {
	TunnelID   int64  `json:"tunnel_id"`
	State      string `json:"state"`
	Entry      string `json:"entry"`
	EntryOK    bool   `json:"entry_ok"`
	DecisiveOK bool   `json:"decisive_ok"`
	Decisive   string `json:"decisive,omitempty"`
	Error      string `json:"error,omitempty"`
}

// TunnelDeployRequest 是部署输入；TaskID 由工具上下文注入，模型不可跨任务。
type TunnelDeployRequest struct {
	TaskID       int64  `json:"task_id"`
	ViaSessionID int64  `json:"via_session_id"`
	Kind         string `json:"kind"`
	Adapter      string `json:"adapter,omitempty"`
	ListenHost   string `json:"listen_host,omitempty"`
	TargetHost   string `json:"target_host,omitempty"`
	TargetPort   int    `json:"target_port,omitempty"`
	VerifyAddr   string `json:"verify_addr,omitempty"`
}

// TunnelRuntime 由 server 实现：DB 台账、Manager、task_scope 与端口池。
type TunnelRuntime interface {
	DeployTunnel(ctx context.Context, req TunnelDeployRequest, actor string) (*TunnelView, error)
	ListTunnels(ctx context.Context, taskID int64) ([]TunnelView, error)
	ProbeTunnel(ctx context.Context, id, taskID int64, actor string) (*TunnelProbeResult, error)
	TeardownTunnel(ctx context.Context, id, taskID int64, actor string) error
}

// defaultTunnelRuntime 是进程级回落（builtinToolsByAgent 用 NewToolSet(nil,"")）。
var defaultTunnelRuntime TunnelRuntime

// SetTunnelRuntime wires the process-wide tunnel runtime (server-injected).
func SetTunnelRuntime(rt TunnelRuntime) { defaultTunnelRuntime = rt }

func (t *ToolSet) tunnelRuntime() TunnelRuntime {
	if t.tunnels != nil {
		return t.tunnels
	}
	return defaultTunnelRuntime
}

func (t *ToolSet) tunnelList() actool.CoreTool {
	return readTool(
		"tunnel_list",
		"列出本任务已部署的多层代理隧道（chisel 反向 socks / 单端口转发，suo5 HTTP socks）。\n"+
			"包含平台回环入口 entry、目标、经哪个会话部署、状态与最近错误。",
		obj(map[string]any{}),
		func(_ context.Context, _ json.RawMessage) (actool.Result, error) {
			rt := t.tunnelRuntime()
			if rt == nil {
				return actool.Errorf("tunnel_list 未启用：隧道运行时未初始化"), nil
			}
			if t.taskID <= 0 {
				return actool.Errorf("tunnel_list 需要任务上下文（当前无 task）"), nil
			}
			items, err := rt.ListTunnels(context.Background(), t.taskID)
			if err != nil {
				return actool.Errorf("列出隧道失败: " + err.Error()), nil
			}
			return jsonResult(map[string]any{"count": len(items), "tunnels": items})
		},
	)
}

func (t *ToolSet) tunnelDeploy() actool.CoreTool {
	return writeTool(
		"tunnel_deploy",
		"经本任务已登记的立足点会话部署一条隧道（真实目标操作）：\n"+
			"  - adapter=chisel kind=socks：目标侧 chisel client 反连平台，平台回环开 socks5 入口；\n"+
			"  - adapter=chisel kind=portfwd：平台回环端口 → 目标侧可达的 target_host:target_port；\n"+
			"  - adapter=suo5 kind=socks（目标无出网）：按会话语言投 suo5.php/jsp 到 webshell 同目录，\n"+
			"    平台直连 payload URL 起 suo5 CLI，平台回环开带 --auth 的 socks5 入口。\n"+
			"部署前服务端校验：会话属于本任务、会话资产与 portfwd 目标在 task_scope 内、端口池可用。\n"+
			"部署过程：chisel 为平台起 server → 投递客户端 → 目标侧拉起；suo5 为经会话 WriteFile 投 payload →\n"+
			"探 URL → 平台起 CLI。两者都以隧道内真实 socks5 CONNECT 为决定性验证，通过才标 alive；\n"+
			"失败逐层回滚并删台账。\n"+
			"依赖：chisel 用 settings tunnel_chisel_path；suo5 用 settings tunnel_suo5_path 与\n"+
			"tunnel_suo5_payloads_dir（或对应 KAIYANG_* 环境变量 / data/tools 默认路径）。\n"+
			"注意：MITM 上游热切换尚未实现（TODO），部署成功后仅记录 socks 入口。",
		obj(map[string]any{
			"kind":           str("隧道类型：socks（反向 socks5）| portfwd（单端口转发）"),
			"via_session_id": idp("部署所用立足点会话 id（session_list 获取）"),
			"adapter":        str("适配器：chisel（默认，反向 TCP）| suo5（HTTP 隧道，仅 kind=socks）"),
			"listen_host":    str("平台监听绑定地址，默认 0.0.0.0"),
			"target_host":    str("portfwd 必填：目标侧可达的主机/IP"),
			"target_port":    intp("portfwd 必填：目标侧端口"),
			"verify_addr":    str("socks 决定性验证目标 host:port（可选，默认平台回连地址）"),
		}, "kind", "via_session_id"),
		func(_ context.Context, in json.RawMessage) (actool.Result, error) {
			rt := t.tunnelRuntime()
			if rt == nil {
				return actool.Errorf("tunnel_deploy 未启用：隧道运行时未初始化"), nil
			}
			if t.taskID <= 0 {
				return actool.Errorf("tunnel_deploy 需要任务上下文（当前无 task）"), nil
			}
			var a struct {
				Kind         string `json:"kind"`
				ViaSessionID int64  `json:"via_session_id"`
				Adapter      string `json:"adapter"`
				ListenHost   string `json:"listen_host"`
				TargetHost   string `json:"target_host"`
				TargetPort   int    `json:"target_port"`
				VerifyAddr   string `json:"verify_addr"`
			}
			if err := json.Unmarshal(in, &a); err != nil {
				return actool.Errorf("invalid input: " + err.Error()), nil
			}
			a.Kind = strings.ToLower(strings.TrimSpace(a.Kind))
			if a.Kind != "socks" && a.Kind != "portfwd" {
				return actool.Errorf("kind 只能是 socks 或 portfwd"), nil
			}
			if a.ViaSessionID <= 0 {
				return actool.Errorf("via_session_id 必填"), nil
			}
			if a.Kind == "portfwd" && (strings.TrimSpace(a.TargetHost) == "" || a.TargetPort <= 0) {
				return actool.Errorf("portfwd 需要 target_host 与 target_port"), nil
			}
			view, err := rt.DeployTunnel(context.Background(), TunnelDeployRequest{
				TaskID: t.taskID, ViaSessionID: a.ViaSessionID, Kind: a.Kind,
				Adapter: a.Adapter, ListenHost: a.ListenHost,
				TargetHost: a.TargetHost, TargetPort: a.TargetPort, VerifyAddr: a.VerifyAddr,
			}, t.worker)
			if err != nil {
				return actool.Errorf("部署失败: " + err.Error()), nil
			}
			written := t.sessionFact(
				fmt.Sprintf("隧道 #%d 部署成功（%s/%s）", view.ID, view.Adapter, view.Kind),
				fmt.Sprintf("入口 %s，经会话 #%d，目标 %s:%d", view.Entry, view.ViaSessionID, view.TargetHost, view.TargetPort),
				"tunnel deploy #"+strconv.FormatInt(view.ID, 10)+": "+view.Entry,
				view.ViaAssetID,
			)
			return jsonResult(map[string]any{
				"tunnel":       view,
				"fact_written": written,
				"note":         "MITM 上游热切换未实现（TODO）：当前仅提供 socks 入口 " + view.Entry,
			})
		},
	)
}

func (t *ToolSet) tunnelProbe() actool.CoreTool {
	return writeTool(
		"tunnel_probe",
		"探活一条隧道并做隧道内决定性拨测：平台侧进程存活 → 入口 TCP 可连 →\n"+
			"经 socks5 真实 CONNECT（或转发口真实 dial）。失败会把台账标为 error 并返回原因。",
		obj(map[string]any{
			"tunnel_id": idp("隧道 id（tunnel_list 获取）"),
		}, "tunnel_id"),
		func(_ context.Context, in json.RawMessage) (actool.Result, error) {
			rt := t.tunnelRuntime()
			if rt == nil {
				return actool.Errorf("tunnel_probe 未启用：隧道运行时未初始化"), nil
			}
			if t.taskID <= 0 {
				return actool.Errorf("tunnel_probe 需要任务上下文（当前无 task）"), nil
			}
			var a struct {
				TunnelID int64 `json:"tunnel_id"`
			}
			if err := json.Unmarshal(in, &a); err != nil {
				return actool.Errorf("invalid input: " + err.Error()), nil
			}
			if a.TunnelID <= 0 {
				return actool.Errorf("tunnel_id 必填"), nil
			}
			res, err := rt.ProbeTunnel(context.Background(), a.TunnelID, t.taskID, t.worker)
			if err != nil {
				return actool.Errorf("探活失败: " + err.Error()), nil
			}
			return jsonResult(res)
		},
	)
}

func (t *ToolSet) tunnelTeardown() actool.CoreTool {
	return writeTool(
		"tunnel_teardown",
		"回收一条隧道：chisel 经会话 kill 目标侧进程（核对 /proc/<pid>/cmdline 防 pid 复用）→\n"+
			"删目标侧临时目录；suo5 经会话删除目标 payload；随后杀平台侧进程 → 删 authfile/日志 →\n"+
			"台账标 stopped。幂等；会话已失联时仍会回收平台侧并记录远端清理缺口。",
		obj(map[string]any{
			"tunnel_id": idp("隧道 id（tunnel_list 获取）"),
		}, "tunnel_id"),
		func(_ context.Context, in json.RawMessage) (actool.Result, error) {
			rt := t.tunnelRuntime()
			if rt == nil {
				return actool.Errorf("tunnel_teardown 未启用：隧道运行时未初始化"), nil
			}
			if t.taskID <= 0 {
				return actool.Errorf("tunnel_teardown 需要任务上下文（当前无 task）"), nil
			}
			var a struct {
				TunnelID int64 `json:"tunnel_id"`
			}
			if err := json.Unmarshal(in, &a); err != nil {
				return actool.Errorf("invalid input: " + err.Error()), nil
			}
			if a.TunnelID <= 0 {
				return actool.Errorf("tunnel_id 必填"), nil
			}
			if err := rt.TeardownTunnel(context.Background(), a.TunnelID, t.taskID, t.worker); err != nil {
				return actool.Errorf("回收失败: " + err.Error()), nil
			}
			return jsonResult(map[string]any{"tunnel_id": a.TunnelID, "state": "stopped"})
		},
	)
}
