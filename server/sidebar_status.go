package server

import "net/http"

// 侧栏实时态势（S2 下放自内部版 908b1eee/d474c53d）：任务运行数 / 可用出口数。
// 页面轮询低频（15s），因此这里只做廉价 COUNT，不触目标、不读大表。
//
// KAIYANG 尚未移植原生 C2 会话表（c2_sessions），c2_online 恒为 0 以保持响应
// 形状与上游前端兼容；接入原生 C2 后只改这一处查询即可。
func (s *Server) sidebarStatus(w http.ResponseWriter, r *http.Request) {
	out := map[string]any{"tasks_running": 0, "c2_online": 0, "proxy_usable": 0}
	if s.m != nil && s.m.pg != nil {
		var n int
		if err := s.m.pg.QueryRow(`SELECT count(*) FROM tasks
WHERE deleted_at IS NULL AND completed_at IS NULL AND paused=false AND peak_hold=false`).Scan(&n); err == nil {
			out["tasks_running"] = n
		}
	}
	if s.m != nil && s.m.traffic != nil {
		out["proxy_usable"] = s.usableProxyCount(s.m.traffic.ProxyPoolStatus())
	}
	writeJSON(w, http.StatusOK, out)
}
