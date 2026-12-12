package server

import (
	"strings"

	"github.com/3169417664/kaiyang/agent"
)

// 运营指令：管理员配置的一段执行策略文本，注入执行面 Agent；planner/goals 不注入。
// 仅文本注入与角色标记消毒，不含拒答词表/重试等安全绕过机制。
const (
	settingOperatorDirective   = "operator_directive"
	settingOperatorDirectiveOn = "operator_directive_enabled"
)

func (s *Server) initOperatorDirective() {
	agent.OperatorDirectiveResolver = func() (string, bool) {
		if s == nil || s.m == nil || s.m.pg == nil {
			return "", false
		}
		txt, _, err := s.m.pg.GetSetting(settingOperatorDirective)
		if err != nil {
			return "", false
		}
		return strings.TrimSpace(txt), s.m.pg.GetBool(settingOperatorDirectiveOn, false)
	}
}
