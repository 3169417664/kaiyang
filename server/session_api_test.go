package server

import (
	"testing"
	"time"
)

func TestParseLsLa(t *testing.T) {
	out := `total 20
drwxr-xr-x 2 root root 4096 Dec 12 10:00 .
drwxr-xr-x 5 root root 4096 Dec 12 09:00 ..
-rw-r--r-- 1 root root  123 Dec 12 10:01 app.conf
lrwxrwxrwx 1 root root    7 Dec 12 10:02 current -> releases/1
drwxr-xr-x 2 www  www  4096 Dec 12 10:03 uploads
`
	entries := parseLsLa(out)
	if len(entries) != 3 {
		t.Fatalf("条目数 = %d, want 3: %+v", len(entries), entries)
	}
	byName := map[string]map[string]any{}
	for _, e := range entries {
		byName[e["name"].(string)] = e
	}
	if e := byName["app.conf"]; e == nil || e["is_dir"].(bool) || e["size"].(int64) != 123 {
		t.Fatalf("app.conf 解析异常: %+v", e)
	}
	if e := byName["uploads"]; e == nil || !e["is_dir"].(bool) {
		t.Fatalf("uploads 解析异常: %+v", e)
	}
	if e := byName["current"]; e == nil {
		t.Fatalf("软链未解析: %+v", entries)
	}
}

func TestSessionShellQuote(t *testing.T) {
	cases := map[string]string{
		"/tmp/a":    "'/tmp/a'",
		"/tmp/a b":  "'/tmp/a b'",
		"/tmp/it's": `'/tmp/it'\''s'`,
		"":          "''",
	}
	for in, want := range cases {
		if got := sessionShellQuote(in); got != want {
			t.Fatalf("quote(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestSessionProbeStale(t *testing.T) {
	if !sessionProbeStale("", time.Minute) {
		t.Fatal("空时间应判陈旧")
	}
	if !sessionProbeStale("not-a-time", time.Minute) {
		t.Fatal("非法时间应判陈旧")
	}
	if sessionProbeStale(time.Now().Format(time.RFC3339), time.Minute) {
		t.Fatal("刚探测过不应判陈旧")
	}
	if !sessionProbeStale(time.Now().Add(-10*time.Minute).Format(time.RFC3339), time.Minute) {
		t.Fatal("10 分钟前应判陈旧")
	}
}

func TestSessionLangFromKind(t *testing.T) {
	cases := map[string]string{
		"http_php":    "php",
		"http_phpcmd": "phpcmd",
		"http_jsp":    "jsp",
		"http_phpenc": "phpenc",
		"http_jspenc": "jspenc",
		"unknown":     "",
	}
	for kind, want := range cases {
		if got := sessionLangFromKind(kind); got != want {
			t.Fatalf("langFromKind(%q) = %q, want %q", kind, got, want)
		}
	}
}
