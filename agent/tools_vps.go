// tools_vps.go：VPS 跳板执行工具（移植自 ARTEX 0.4.8）。
//
// 平台托管的 VPS 既是跳板也是监听宿主：起 frps、起反弹监听、把 VPS 当出口——
// 比在目标机上硬开端口稳，也不暴露平台自身 IP。
//
// 与 session 工具同样的边界：SSH 私钥/口令只在平台进程里，agent 只拿到命令
// 输出；凭据由 server 侧解析，这里只做参数校验。
package agent

import (
	"context"
	"encoding/json"
	"strings"
	"time"

	actool "github.com/Autumn-27/norma/tool"
)

// VPSRunnerFunc 由 server 注入：在指定 VPS 上执行一条命令，返回结构化结果 JSON。
// vps 为空表示「唯一一台」。
type VPSRunnerFunc func(ctx context.Context, vps, command string, timeout time.Duration) (string, error)

var vpsRunner VPSRunnerFunc

// SetVPSRunner 注入 VPS 执行实现（server 启动时调用）。
func SetVPSRunner(f VPSRunnerFunc) { vpsRunner = f }

func (t *ToolSet) vpsExec() actool.CoreTool {
	return actool.Build(actool.Spec{
		Name: "vps_exec",
		Description: "【VPS 跳板】在平台已登记的 VPS（跳板 / 监听宿主）上执行一条 shell 命令。" +
			"用于起 frps 打通内网、起反弹监听、把 VPS 当代理出口。私钥/口令由平台托管，你不需要也不要索取。" +
			"vps 填名称或 id，只登记了一台时可留空。非零退出码会照常回显输出与 exit_code。" +
			"长驻进程（frps/监听器）请自己 nohup 或配 systemd 后再返回，别占着调用等着它跑。",
		Schema: map[string]any{
			"type": "object",
			"properties": map[string]any{
				"vps":     map[string]any{"type": "string", "description": "哪台 VPS：名称或 id；只登记了一台时可留空"},
				"command": map[string]any{"type": "string", "description": "要执行的命令，例如 systemctl start frps / nohup ./frps -c frps.toml &"},
				"timeout_ms": map[string]any{
					"type": "integer", "description": "超时毫秒（默认 60000，最大 600000）",
				},
			},
			"required": []string{"command"},
		},
		ReadOnly: func(json.RawMessage) bool { return false },
		Run: func(ctx context.Context, in json.RawMessage, _ *actool.ToolContext) (actool.Result, error) {
			var a struct {
				VPS       string `json:"vps"`
				Command   string `json:"command"`
				TimeoutMS int    `json:"timeout_ms"`
			}
			if err := json.Unmarshal(in, &a); err != nil {
				return actool.Errorf("参数解析失败: " + err.Error()), nil
			}
			cmd := strings.TrimSpace(a.Command)
			if cmd == "" {
				return actool.Errorf("command 不能为空"), nil
			}
			if vpsRunner == nil {
				return actool.Errorf("VPS 子系统未启用：请在「系统配置 → VPS」登记跳板机"), nil
			}
			timeout := time.Duration(a.TimeoutMS) * time.Millisecond
			if timeout <= 0 {
				timeout = 60 * time.Second
			}
			if timeout > 10*time.Minute {
				timeout = 10 * time.Minute
			}
			cctx, cancel := context.WithTimeout(ctx, timeout)
			defer cancel()
			out, err := vpsRunner(cctx, strings.TrimSpace(a.VPS), cmd, timeout)
			if err != nil {
				return actool.Errorf("vps_exec 失败: " + err.Error()), nil
			}
			return actool.Text(out), nil
		},
	})
}
