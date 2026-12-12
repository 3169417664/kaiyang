package notify

import (
	"strings"
	"testing"
)

func TestDefaultSwitches(t *testing.T) {
	got := DefaultSwitches()
	if !got.FindingCreated || !got.TaskCompleted || got.GoalAchieved {
		t.Fatalf("default switches = %+v, want finding/task on and goal off", got)
	}
}

func TestResolveSwitchesChannelPriority(t *testing.T) {
	f := Filter{}
	off := false
	on := true
	f.OnFindingCreated = &off
	f.OnGoalAchieved = &on
	got := ResolveSwitches(f, DefaultSwitches())
	if got.FindingCreated {
		t.Fatal("channel-level false must override global true")
	}
	if !got.GoalAchieved {
		t.Fatal("channel-level true must override global false")
	}
	if !got.TaskCompleted {
		t.Fatal("unset channel switch must inherit the global value")
	}
}

func TestMatchTaskAndGoalSwitches(t *testing.T) {
	task := Snapshot{Kind: EventTaskCompleted, TaskID: 7}
	if MatchWithSwitches(Filter{}, task, SwitchSet{FindingCreated: true, TaskCompleted: true}) != true {
		t.Fatal("task_completed should pass when enabled")
	}
	if MatchWithSwitches(Filter{}, task, SwitchSet{TaskCompleted: false}) {
		t.Fatal("task_completed must be dropped when disabled")
	}
	goal := Snapshot{Kind: EventGoalAchieved, TaskID: 7}
	if MatchWithSwitches(Filter{}, goal, SwitchSet{GoalAchieved: false}) {
		t.Fatal("goal_achieved must default to dropped")
	}
	if !MatchWithSwitches(Filter{}, goal, SwitchSet{GoalAchieved: true}) {
		t.Fatal("goal_achieved should pass when enabled")
	}
	// Task scoping still applies to task/goal events.
	other := Filter{TaskIDs: []int64{8}}
	if MatchWithSwitches(other, goal, SwitchSet{GoalAchieved: true}) {
		t.Fatal("task_id filter must apply to goal events")
	}
	created := Snapshot{Kind: EventFindingCreated, Severity: "high"}
	if MatchWithSwitches(Filter{}, created, SwitchSet{FindingCreated: false}) {
		t.Fatal("finding_created must be dropped when disabled")
	}
}

func TestTaskSummaryRender(t *testing.T) {
	msg := Message{Items: []Item{{
		IsTask:          true,
		TaskName:        "外网打点",
		GoalsMet:        2,
		GoalsTotal:      3,
		FindingsTotal:   4,
		FindingsSummary: "严重 1 / 高 2",
		AssetCount:      12,
		DurationSec:     3725,
	}}}
	md, kept := markdownBody(msg, 0)
	if kept != 1 {
		t.Fatalf("kept = %d, want 1", kept)
	}
	for _, want := range []string{"任务完成", "2/3", "严重 1 / 高 2", "资产", "12", "1h2m5s"} {
		if !strings.Contains(md, want) {
			t.Fatalf("task summary missing %q in:\n%s", want, md)
		}
	}
	if html := htmlItem(msg.Items[0], true); !strings.Contains(html, "2/3") || !strings.Contains(html, "12") {
		t.Fatalf("html task summary missing fields:\n%s", html)
	}
}
