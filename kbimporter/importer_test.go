package kbimporter

import (
	"strings"
	"testing"
)

func TestParseRecordFields(t *testing.T) {
	var r Record
	line := `{"code":"x","title":"T","category":"sqli","license":"MIT","content":"payload"}`
	if err := jsonUnmarshal([]byte(line), &r); err != nil {
		t.Fatal(err)
	}
	if r.Title != "T" || r.Category != "sqli" || r.Content != "payload" {
		t.Fatalf("bad parse: %+v", r)
	}
}

func TestRecordRequiresTitleAndLicense(t *testing.T) {
	// 仅断言结构约束（导入测试需要 PG）。
	for _, c := range []struct {
		line string
		ok   bool
	}{
		{`{"title":"T","license":"MIT"}`, true},
		{`{"title":"T"}`, false},
		{`{"license":"MIT"}`, false},
	} {
		var r Record
		_ = jsonUnmarshal([]byte(c.line), &r)
		got := strings.TrimSpace(r.Title) != "" && strings.TrimSpace(r.License) != ""
		if got != c.ok {
			t.Fatalf("%s => %v want %v", c.line, got, c.ok)
		}
	}
}
