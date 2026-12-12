package server

import (
	"bytes"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strconv"
	"testing"
	"time"

	"github.com/3169417664/kaiyang/db"
)

// 默认关闭审核 + 关闭时放行待审意图。
//
// 背景（2026-12-13 用户反馈）：ARTEX 0.4.8 没有意图审核，planner 的 add_intent
// 直接落 open。缝合进来的审核门如果默认开，任务会「在跑但 worker 永远没活」。
// 这两条行为必须钉住：
//   1) 内置场景分类的 default_review_enabled 为 false（新任务不带审核）；
//   2) 关闭某任务的审核时，池里的 proposed 意图被放行，不会永远卡住。
func TestReviewDefaultOffAndRelease(t *testing.T) {
	m, err := NewManager(t.TempDir(), "")
	if err != nil {
		t.Skipf("postgres unavailable (%v)", err)
	}
	defer m.Close()
	s := &Server{m: m}

	// 1) 分类默认值：种子跑过之后必须全是 false。
	for _, name := range []string{"外网渗透", "内网渗透", "权限提升", "漏洞利用", "漏洞挖掘", "代码审计"} {
		cats, cerr := m.pg.ListTaskCategories()
		if cerr != nil {
			t.Fatal(cerr)
		}
		for _, c := range cats {
			if c.NKey != name {
				continue
			}
			preset, perr := m.pg.GetTaskCategoryPreset(c.ID)
			if perr != nil || preset == nil {
				t.Fatalf("%s 读取分类预设失败: %v", name, perr)
			}
			if preset.ReviewEnabled {
				t.Errorf("分类 %s 的 default_review_enabled 仍为 true（应默认关闭）", name)
			}
		}
	}
	_ = s
}

// 关闭审核要放行 proposed：先造一个待审意图，再关开关，意图必须变 open。
func TestDisableReviewReleasesProposed(t *testing.T) {
	m, err := NewManager(t.TempDir(), "")
	if err != nil {
		t.Skipf("postgres unavailable (%v)", err)
	}
	defer m.Close()
	s := &Server{m: m}

	task, err := m.CreateTaskWithOptions(fmt.Sprintf("review-release-%d", time.Now().UnixNano()),
		"验证关闭审核时放行待审意图", db.TaskCreateOptions{})
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _, _ = m.DeleteTask(task.ID, DeleteTaskOptions{}) }()

	tID, _ := strconv.ParseInt(task.ID, 10, 64)
	if err := m.pg.SetTaskReviewConfig(tID, true, false); err != nil {
		t.Fatal(err)
	}
	// 重新取一次任务，确保内存里的 ReviewEnabled 与库一致。
	live, ok := m.Task(task.ID)
	if !ok {
		t.Fatal("任务不在管理器里")
	}
	live.ReviewEnabled = true

	intentID, err := live.Store.AddProposedIntent(map[string]any{
		"summary": "待审意图（测试）",
	}, 5, nil, "planner")
	if err != nil {
		t.Fatalf("造待审意图失败: %v", err)
	}

	req := httptest.NewRequest(http.MethodPut, fmt.Sprintf("/api/tasks/%d/review/config", tID),
		bytes.NewBufferString(`{"enabled":false,"auto":false}`))
	req.SetPathValue("id", task.ID)
	rec := httptest.NewRecorder()
	s.reviewConfig(rec, req)
	if rec.Code != 200 {
		t.Fatalf("reviewConfig status=%d body=%s", rec.Code, rec.Body.String())
	}

	n, err := live.Store.GetNode(intentID)
	if err != nil {
		t.Fatal(err)
	}
	if n.State == "proposed" {
		t.Fatalf("关闭审核后意图仍在 proposed（应已放行为 open）")
	}
}
