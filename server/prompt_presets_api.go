package server

import (
	"net/http"

	"github.com/3169417664/kaiyang/agent"
)

// GET /api/agents/{key}/prompt-presets
//
// 返回该 agent 可套用的内置提示词模板（目前只有 ARTEX 0.4.8 的 planner/worker）。
// 只读接口：给编辑器做「套用模板」下拉，不写入任何东西——套用后仍走
// PUT /api/agents/{key}/prompt 的正常保存为版本流程。
func (s *Server) pgPromptPresets(w http.ResponseWriter, r *http.Request) {
	pg, a, ok := s.agentByKey(w, r)
	if !ok {
		return
	}
	_ = pg
	presets := agent.PromptPresets(a.Key)
	if presets == nil {
		presets = []agent.PromptPreset{}
	}
	writeJSON(w, http.StatusOK, map[string]any{"presets": presets})
}
