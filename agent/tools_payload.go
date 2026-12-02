package agent

// Payload Lab 工具：模板/编码/哈希/自检。生成物只落任务/平台目录，
// 不执行、不自动投递；是否用于目标由后续 WebShell/C2 等执行类工具决定。
// 自检闸门：包含平台标识/私钥等 high 级发现的生成物拒绝落盘。

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"github.com/3169417664/kaiyang/db"
	"github.com/3169417664/kaiyang/payload"
	actool "github.com/Autumn-27/norma/tool"
)

// payloadAdminOnly 是 Payload Lab 工具的统一管理员闸门。
// 与 HTTP 面 /api/payload-lab/* 的 admin-only 映射一致：非管理员发起的
// 任务/会话即便被误绑定也拿不到模板/构建/自检能力（fail-closed）。
func payloadAdminOnly(ctx context.Context) (actool.Result, bool) {
	if !RunAdminFrom(ctx) {
		return actool.Errorf("Payload Lab 仅管理员可用"), true
	}
	return actool.Result{}, false
}

type PayloadLabStore interface {
	PayloadBuild(ctx context.Context, taskID int64, in payload.BuildInput) (map[string]any, error)
	PayloadBuilds(ctx context.Context, taskID int64) ([]db.PayloadBuild, error)
}

var payloadLab PayloadLabStore

func SetPayloadLabStore(s PayloadLabStore) { payloadLab = s }

func (t *ToolSet) payloadList() actool.CoreTool {
	return readTool("payload_list",
		"列出 Payload Lab 的可用模板与最近构建历史（模板 id/语言/参数；历史含 sha256/路径/自检摘要）。",
		obj(map[string]any{"history_limit": intp("历史条数，默认 20")}),
		func(ctx context.Context, in json.RawMessage) (actool.Result, error) {
			if r, bad := payloadAdminOnly(ctx); bad {
				return r, nil
			}
			if payloadLab == nil {
				return actool.Errorf("Payload Lab 未启用"), nil
			}
			var a struct {
				Limit int `json:"history_limit"`
			}
			_ = json.Unmarshal(in, &a)
			rows, err := payloadLab.PayloadBuilds(ctx, t.taskID)
			if err != nil {
				return actool.Errorf(err.Error()), nil
			}
			limit := a.Limit
			if limit <= 0 || limit > 100 {
				limit = 20
			}
			if len(rows) > limit {
				rows = rows[:limit]
			}
			return jsonResult(map[string]any{"templates": payload.Templates(), "builds": rows})
		})
}

func (t *ToolSet) payloadGenerate() actool.CoreTool {
	return writeTool("payload_generate",
		"按模板生成一个经编码/哈希/静态自检的载荷文件（不执行、不投递）。模板/参数先用 payload_list 查；自检不通过会拒绝落盘。",
		obj(map[string]any{
			"template": str("模板 id，如 php-eval / ps1-iex"),
			"params":   map[string]any{"type": "object", "description": "模板参数，如 {\"param\":\"c\"} 或 {\"url\":\"https://...\"}"},
			"encoders": map[string]any{"type": "array", "items": map[string]any{"type": "string"}, "description": "可选单层编码：base64 / hex / xor:<key>"},
			"task_id":  idp("可选：绑定任务（默认当前任务）"),
		}, "template"),
		func(ctx context.Context, in json.RawMessage) (actool.Result, error) {
			if r, bad := payloadAdminOnly(ctx); bad {
				return r, nil
			}
			if payloadLab == nil {
				return actool.Errorf("Payload Lab 未启用"), nil
			}
			var a struct {
				Template string            `json:"template"`
				Params   map[string]string `json:"params"`
				Encoders []string          `json:"encoders"`
				TaskID   json.RawMessage   `json:"task_id"`
			}
			_ = json.Unmarshal(in, &a)
			taskID := t.taskID
			if id := pid(a.TaskID); id > 0 {
				taskID = id
			}
			out, err := payloadLab.PayloadBuild(ctx, taskID, payload.BuildInput{
				Template: a.Template, Params: a.Params, Encoders: a.Encoders,
			})
			if err != nil {
				return actool.Errorf(err.Error()), nil
			}
			return jsonResult(out)
		})
}

func (t *ToolSet) payloadScan() actool.CoreTool {
	return readTool("payload_scan",
		"对一个载荷文件（任务目录内相对路径）或直接给出的源码做本地静态自检：平台标识/私钥/硬编码凭据/执行面。不是 AV 结论。",
		obj(map[string]any{
			"path":   str("任务目录内相对路径（与 source 二选一）"),
			"source": str("直接给源码文本（与 path 二选一）"),
		}),
		func(ctx context.Context, in json.RawMessage) (actool.Result, error) {
			if r, bad := payloadAdminOnly(ctx); bad {
				return r, nil
			}
			var a struct {
				Path   string `json:"path"`
				Source string `json:"source"`
			}
			_ = json.Unmarshal(in, &a)
			src := a.Source
			if strings.TrimSpace(a.Path) != "" {
				p, err := t.payloadResolvePath(a.Path)
				if err != nil {
					return actool.Errorf(err.Error()), nil
				}
				raw, err := os.ReadFile(p)
				if err != nil {
					return actool.Errorf("读取文件失败: " + err.Error()), nil
				}
				if len(raw) > 2<<20 {
					return actool.Errorf("文件超过 2MB，拒绝静态扫描"), nil
				}
				src = string(raw)
			}
			if strings.TrimSpace(src) == "" {
				return actool.Errorf("path 与 source 至少给一个"), nil
			}
			return jsonResult(payload.Scan(src))
		})
}

func (t *ToolSet) PayloadLabTools() []actool.CoreTool {
	return []actool.CoreTool{t.payloadList(), t.payloadGenerate(), t.payloadScan()}
}

// payloadResolvePath 把任务内相对路径解析成绝对路径，并做词法 + 符号链接
// 双重越界校验。语义与 code_audit 的路径解析一致：worker 的 runDir 是
// tasks/<id>/iN，planner/mainagent 是 tasks/<id>，两者都要能用同一相对路径命中。
func (t *ToolSet) payloadResolvePath(p string) (string, error) {
	if strings.TrimSpace(t.runDir) == "" {
		return "", fmt.Errorf("本次 run 没有工作目录")
	}
	root := filepath.Dir(t.runDir)
	if filepath.Base(root) == "tasks" { // planner/mainagent 注入的就是任务目录
		root = t.runDir
	}
	if filepath.Base(root) == "shared" {
		root = filepath.Dir(root)
	}
	within := func(candidate string) bool {
		rel, err := filepath.Rel(root, candidate)
		return err == nil && rel != ".." && !strings.HasPrefix(rel, ".."+string(os.PathSeparator))
	}
	realRoot, rerr := filepath.EvalSymlinks(root)
	if rerr != nil {
		realRoot = filepath.Clean(root)
	}
	symlinkSafe := func(candidate string) bool {
		real, err := filepath.EvalSymlinks(candidate)
		if err != nil {
			return false
		}
		rel, err := filepath.Rel(realRoot, real)
		return err == nil && rel != ".." && !strings.HasPrefix(rel, ".."+string(os.PathSeparator))
	}
	clean := filepath.Clean(strings.TrimSpace(p))
	if filepath.IsAbs(clean) {
		if !within(clean) {
			return "", fmt.Errorf("路径必须位于任务工作目录内（相对路径基准：%s）", root)
		}
		if _, err := os.Stat(clean); err != nil {
			return "", fmt.Errorf("路径不存在：%s", p)
		}
		if !symlinkSafe(clean) {
			return "", fmt.Errorf("路径经符号链接解析后逃逸出任务工作目录：%s", p)
		}
		return clean, nil
	}
	candidates := []string{filepath.Join(t.runDir, clean), filepath.Join(root, clean)}
	if t.runDir == root {
		candidates = candidates[:1]
	}
	for _, c := range candidates {
		if !within(c) {
			return "", fmt.Errorf("路径逃逸出任务工作目录：%s（相对路径基准：%s）", p, root)
		}
		if _, err := os.Stat(c); err == nil {
			if !symlinkSafe(c) {
				return "", fmt.Errorf("路径经符号链接解析后逃逸出任务工作目录：%s", p)
			}
			return c, nil
		}
	}
	return "", fmt.Errorf("路径不存在：%s（已尝试 %s）", p, strings.Join(candidates, " 与 "))
}
