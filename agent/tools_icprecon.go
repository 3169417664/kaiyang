// tools_icprecon.go：综合备案查询工具（issue #83）——按企业名/域名/备案号
// 查询工信部备案关联的网站、APP、小程序。默认 web/app/mapp 三类全查，补齐
// 信息收集阶段只收域名、漏掉移动端与小程序资产的缺口。
//
// 与 asset_map_search 一样由平台代查：API key 只留在 server 进程的 settings，
// 不进入 Agent 上下文或 Bash 子进程环境。
package agent

import (
	"context"
	"encoding/json"
	"strings"
	"time"

	actool "github.com/Autumn-27/norma/tool"
)

// ICPFilingSearchFunc 由 server 注入：用平台托管的综合备案查询 key 执行一次
// 查询，返回结果 JSON（结构见 reconmap.ICPResult）。
type ICPFilingSearchFunc func(ctx context.Context, keyword string, types []string, limit int) (string, error)

var icpFilingSearcher ICPFilingSearchFunc

// SetICPFilingSearcher 注入综合备案查询实现（server 启动时调用）。
func SetICPFilingSearcher(f ICPFilingSearchFunc) { icpFilingSearcher = f }

func (t *ToolSet) icpFilingSearch() actool.CoreTool {
	return readTool("icp_filing_search",
		"【综合备案查询】按企业名称 / 域名 / ICP备案号查询工信部备案关联的"+
			"网站域名、APP、小程序资产（默认 web+app+mapp 三类全查，不要只查 web）。"+
			"信息收集阶段拿到单位名/域名/备案号后优先调用，补齐移动端与小程序资产面。"+
			"API key 由管理员在「系统 -> 资产测绘 API -> 综合备案查询」配置，由平台代查。"+
			"查到的结果必须用 insert_assets 登记进资产图才生效：web → type=root_domain/subdomain（domain、icp）；"+
			"app/mapp → type=app（app_name=name、category=service_type、app_icp=icp、bundle_id=bundle_id、description=description，归属企业已知时带 company_id=company_id，否则任务有范围审批时会被隔离区拦截）。"+
			"查询结果只是备案线索，不能直接当漏洞。",
		obj(map[string]any{
			"keyword": str("企业名称、域名、ICP备案号或 App/小程序名称"),
			"types": map[string]any{
				"type":        "array",
				"items":       map[string]any{"type": "string", "enum": []string{"web", "app", "mapp"}},
				"description": "查询类型：web=网站/域名，app=APP，mapp=小程序；默认三类全查",
			},
			"limit": intp("返回条数上限（默认 30，最大 100，跨类型去重后总数）"),
		}, "keyword"),
		func(ctx context.Context, in json.RawMessage) (actool.Result, error) {
			var a struct {
				Keyword string          `json:"keyword"`
				Types   json.RawMessage `json:"types"`
				Limit   int             `json:"limit"`
			}
			if err := json.Unmarshal(in, &a); err != nil {
				return actool.Errorf("参数解析失败: " + err.Error()), nil
			}
			kw := strings.TrimSpace(a.Keyword)
			if kw == "" {
				return actool.Errorf("keyword 不能为空（企业名/域名/备案号）"), nil
			}
			types, err := parseICPTypesArg(a.Types)
			if err != nil {
				return actool.Errorf(err.Error()), nil
			}
			if a.Limit <= 0 {
				a.Limit = 30
			}
			if a.Limit > 100 {
				a.Limit = 100
			}
			if icpFilingSearcher == nil {
				return actool.Text("综合备案查询未启用：管理员需在「系统 -> 资产测绘 API -> 综合备案查询」填写 API key 与地址。"), nil
			}
			cctx, cancel := context.WithTimeout(ctx, 60*time.Second)
			defer cancel()
			out, err := icpFilingSearcher(cctx, kw, types, a.Limit)
			if err != nil {
				if strings.Contains(err.Error(), "未配置") {
					return actool.Text("综合备案查询未启用：管理员需在「系统 -> 资产测绘 API -> 综合备案查询」填写 API key。"), nil
				}
				return actool.Errorf("综合备案查询失败: " + err.Error()), nil
			}
			return actool.Text(out), nil
		})
}

// parseICPTypesArg 兼容数组（["web","app"]）与字符串（"web,app,mapp"）两种入参。
func parseICPTypesArg(raw json.RawMessage) ([]string, error) {
	trim := strings.TrimSpace(string(raw))
	if trim == "" || trim == "null" {
		return nil, nil
	}
	var arr []string
	if err := json.Unmarshal(raw, &arr); err == nil {
		return arr, nil
	}
	var one string
	if err := json.Unmarshal(raw, &one); err == nil {
		return strings.FieldsFunc(one, func(r rune) bool {
			return r == ',' || r == '，' || r == '/' || r == '|' || r == ' ' || r == '\t'
		}), nil
	}
	return nil, errInvalidICPTypes
}

type icpTypesArgError struct{}

func (icpTypesArgError) Error() string {
	return "types 格式错误：应为 web/app/mapp 数组或逗号分隔字符串"
}

var errInvalidICPTypes error = icpTypesArgError{}
