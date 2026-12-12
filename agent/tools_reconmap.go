// tools_reconmap.go：资产测绘查询工具（FOFA / 奇安信 Hunter / 360 Quake）。
//
// 为什么由平台代查而不是让模型自己 curl：
//   - API key 只存在平台进程里，agent 的 Bash 子进程环境已被清洗（见
//     agent/provider.go 的敏感环境清除），模型拿不到 key，也不该拿到；
//   - 结果统一裁剪成结构化摘要，避免整段 JSON 灌进上下文。
//
// 工具与 server 之间用进程级 resolver 解耦：agent 包不依赖 server 包。
package agent

import (
	"context"
	"encoding/json"
	"strings"
	"time"

	actool "github.com/Autumn-27/norma/tool"
)

// AssetMapSearchFunc 由 server 注入：用平台托管的 API key 执行一次测绘查询，
// 返回结果 JSON（结构见 reconmap.Result）。
type AssetMapSearchFunc func(ctx context.Context, provider, query string, limit int) (string, error)

var assetMapSearcher AssetMapSearchFunc

// SetAssetMapSearcher 注入资产测绘查询实现（server 启动时调用）。
func SetAssetMapSearcher(f AssetMapSearchFunc) { assetMapSearcher = f }

func (t *ToolSet) assetMapSearch() actool.CoreTool {
	return actool.Build(actool.Spec{
		Name: "asset_map_search",
		Description: "【资产测绘】用平台已配置的 FOFA / Hunter / Quake API key 查询互联网资产，返回结构化命中列表。" +
			"API key 由管理员在「系统配置 → 资产测绘 API」统一填写，你不需要也不要尝试获取 key。" +
			"provider 三选一：fofa / hunter / quake。query 用各平台自己的语法（FOFA 与 Hunter 接近 `domain=\"x.com\"`、`cert=\"x\"`；" +
			"Quake 用 `domain: \"x.com\"`、`ip: \"1.1.1.0/24\"`）。查到的资产要用 insert_assets 登记进资产图，才算进入任务范围。" +
			"调用前先想清楚查询串——测绘平台按次计费，别拿它当网页爬虫刷。",
		Schema: map[string]any{
			"type": "object",
			"properties": map[string]any{
				"provider": map[string]any{"type": "string", "description": "平台：fofa / hunter / quake"},
				"query":    map[string]any{"type": "string", "description": "平台查询语法，例如 domain=\"example.com\" 或 cert=\"example.com\""},
				"limit":    map[string]any{"type": "integer", "description": "返回条数（默认 20，最大 100）"},
			},
			"required": []string{"provider", "query"},
		},
		ReadOnly: func(json.RawMessage) bool { return true },
		Run: func(ctx context.Context, in json.RawMessage, _ *actool.ToolContext) (actool.Result, error) {
			var a struct {
				Provider string `json:"provider"`
				Query    string `json:"query"`
				Limit    int    `json:"limit"`
			}
			if err := json.Unmarshal(in, &a); err != nil {
				return actool.Errorf("参数解析失败: " + err.Error()), nil
			}
			p := strings.ToLower(strings.TrimSpace(a.Provider))
			switch p {
			case "fofa", "hunter", "quake":
			default:
				return actool.Errorf("provider 必须是 fofa / hunter / quake"), nil
			}
			if strings.TrimSpace(a.Query) == "" {
				return actool.Errorf("query 不能为空"), nil
			}
			if assetMapSearcher == nil {
				return actool.Errorf("资产测绘未启用：管理员需在「系统配置 → 资产测绘 API」填写 FOFA/Hunter/Quake 的 key"), nil
			}
			cctx, cancel := context.WithTimeout(ctx, 45*time.Second)
			defer cancel()
			out, err := assetMapSearcher(cctx, p, strings.TrimSpace(a.Query), a.Limit)
			if err != nil {
				// 失败原样上报（未配置 key / 额度不足 / DSL 语法错是三件不同的事）。
				return actool.Errorf("查询失败: " + err.Error()), nil
			}
			return actool.Text(out), nil
		},
	})
}
