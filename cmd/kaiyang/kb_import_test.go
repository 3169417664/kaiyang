package main

import "testing"

func TestRedactSecrets(t *testing.T) {
	in := "password = hunter2\nBearer abcdefghijklmnopqrstuvwxyz\npostgres://u:p@db/x"
	out, n := redactSecrets(in)
	if n < 3 {
		t.Fatalf("expected >=3 redactions, got %d: %s", n, out)
	}
	if out == in {
		t.Fatal("no redaction applied")
	}
	if !contains(out, "password") {
		t.Fatal("key name should be preserved")
	}
}

func TestImportable(t *testing.T) {
	if err := importable("a.md", "MIT", false); err != nil {
		t.Fatal(err)
	}
	if err := importable("a.exe", "MIT", false); err == nil {
		t.Fatal("exe should be rejected")
	}
	if err := importable("a.md", "unknown", false); err == nil {
		t.Fatal("unknown license should be rejected")
	}
	if err := importable("a.md", "unknown", true); err != nil {
		t.Fatal(err)
	}
}

func contains(s, sub string) bool {
	return len(s) >= len(sub) && (s == sub || len(s) > 0 && indexOf(s, sub) >= 0)
}

func indexOf(s, sub string) int {
	for i := 0; i+len(sub) <= len(s); i++ {
		if s[i:i+len(sub)] == sub {
			return i
		}
	}
	return -1
}
