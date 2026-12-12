package db

import (
	"context"
	"encoding/json"
	"fmt"
	"log"
	"strings"
	"time"

	"github.com/3169417664/kaiyang/notify"
)

// pushGoalAchieved 写一条 goal_achieved 事件。尽力而为：失败只记日志，
// 不阻断目标状态更新。
func (s *ExplorationStore) pushGoalAchieved(goal *Node) {
	if s == nil || s.db == nil || goal == nil {
		return
	}
	var taskID int64
	var taskName string
	_ = s.db.QueryRow(`SELECT id, COALESCE(NULLIF(TRIM(name),''), COALESCE(description,''))
FROM tasks WHERE exploration_id=$1`, s.expID).Scan(&taskID, &taskName)
	if taskID == 0 {
		return
	}
	var goalsTotal, goalsMet int
	_ = s.db.QueryRow(`SELECT count(*), count(*) FILTER (WHERE state='met')
FROM exploration_nodes WHERE exploration_id=$1 AND kind=$2`, s.expID, KindGoal).
		Scan(&goalsTotal, &goalsMet)
	name := strings.TrimSpace(taskName)
	if r := []rune(name); len(r) > 40 {
		name = string(r[:40]) + "…"
	}
	if name == "" {
		name = fmt.Sprintf("任务 #%d", taskID)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()
	snap := notify.Snapshot{
		Kind:      notify.EventGoalAchieved,
		TaskID:    taskID,
		TaskName:  name,
		GoalName:  goalNodeTitle(goal),
		GoalIndex: goalsMet,
		GoalTotal: goalsTotal,
	}
	if _, err := s.db.AddNotificationEvent(ctx, notify.EventGoalAchieved, 0, snap); err != nil {
		log.Printf("[notify] 目标达成事件写入失败 task=%d goal=%d: %v", taskID, goal.ID, err)
	}
}

// goalNodeTitle 从 goal 节点 payload 里取可读标题。
func goalNodeTitle(n *Node) string {
	if n == nil {
		return ""
	}
	var p struct {
		Title       string `json:"title"`
		Name        string `json:"name"`
		Text        string `json:"text"`
		Description string `json:"description"`
		Goal        string `json:"goal"`
	}
	_ = json.Unmarshal(n.Payload, &p)
	for _, v := range []string{p.Title, p.Name, p.Text, p.Description, p.Goal} {
		if v = strings.TrimSpace(v); v != "" {
			if r := []rune(v); len(r) > 80 {
				return string(r[:80]) + "…"
			}
			return v
		}
	}
	return fmt.Sprintf("目标 #%d", n.ID)
}
