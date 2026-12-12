package server

import "net/http"

// GET /api/review/pending
//
// 汇总「有待审意图」的任务与条数。存在的理由：审核开启（review_enabled）时
// planner 只能把意图交到 proposed 池，worker 领不到任何东西——任务看起来
// 「跑着但没动静」。运营方需要一个一眼能看到的地方，否则就变成
// 「以为 Agent 坏了」的静默故障（2026-12-13 在测试机上正是这个现象）。
//
// 只读、按 task:read 放行；不返回意图正文（正文走 /tasks/{id}/review/proposed）。
func (s *Server) getReviewPendingSummary(w http.ResponseWriter, r *http.Request) {
	pg := s.pg(w)
	if pg == nil {
		return
	}
	rows, err := pg.Query(`
SELECT t.id, t.name, count(*)::int
FROM exploration_nodes n
JOIN tasks t ON t.exploration_id = n.exploration_id
WHERE n.kind = 'intent'
  AND n.state = 'proposed'
  AND COALESCE(n.payload->>'review_status', '') = 'pending'
GROUP BY t.id, t.name
ORDER BY count(*) DESC, t.id`)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	defer rows.Close()
	type item struct {
		TaskID   int64  `json:"task_id"`
		TaskName string `json:"task_name"`
		Count    int    `json:"count"`
	}
	out := []item{}
	total := 0
	for rows.Next() {
		var it item
		if err := rows.Scan(&it.TaskID, &it.TaskName, &it.Count); err != nil {
			writeErr(w, http.StatusInternalServerError, err.Error())
			return
		}
		total += it.Count
		out = append(out, it)
	}
	if err := rows.Err(); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"total": total, "tasks": out})
}
