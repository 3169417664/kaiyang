// suo5.go 是 suo5 适配器的占位实现。
//
// TODO(P1.1)：suo5 需要「payload 写进 webshell 同目录 + 平台侧 suo5 客户端轮询
// payload URL」的部署/回收闭环（计划生成见 tunnel.PlanSuo5，参数已可持久化）。
// 当前版本只交付 chisel 适配器的最小闭环；Deploy 会在落台账前返回明确 TODO
// 错误，不会留下半部署状态。
package tunnel

import (
	"context"
	"fmt"

	"github.com/3169417664/kaiyang/db"
	"github.com/3169417664/kaiyang/session"
)

// SelectPayload 从 payloads 目录挑选与会话类型匹配的载荷（供后续 suo5 部署用）。
func (m *Manager) SelectPayload(kind string) (file, name string, err error) {
	return SelectSuo5Payload(m.suo5PayloadsDir, kind)
}

func (m *Manager) deploySuo5(ctx context.Context, p *Plan) (*db.TunnelRecord, error) {
	return nil, fmt.Errorf("suo5 adapter 尚未实现（TODO P1.1）：当前版本仅支持 adapter=chisel；已持久化的计划可后续重放")
}

func (m *Manager) removePayload(ctx context.Context, sess session.Session, p *Plan) {
}
