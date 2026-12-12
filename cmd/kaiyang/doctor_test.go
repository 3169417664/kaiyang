package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestReadEnvFileValue(t *testing.T) {
	p := filepath.Join(t.TempDir(), "kaiyang.env")
	if err := os.WriteFile(p, []byte("# comment\nKAIYANG_CALLBACK_ADDR=\"10.0.0.5:9001\"\nOTHER=1\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if v, ok := readEnvFileValue(p, "KAIYANG_CALLBACK_ADDR"); !ok || v != "10.0.0.5:9001" {
		t.Fatalf("readEnvFileValue = %q,%v", v, ok)
	}
	if _, ok := readEnvFileValue(p, "MISSING"); ok {
		t.Fatal("missing key should report ok=false")
	}
}

func TestCallbackAddrEnvPriority(t *testing.T) {
	t.Setenv("KAIYANG_CALLBACK_ADDR", "1.2.3.4:443")
	got, src := callbackAddr()
	if got != "KAIYANG_CALLBACK_ADDR = 1.2.3.4:443" || src != "" {
		t.Fatalf("callbackAddr = %q,%q", got, src)
	}
}

func TestDoctorToolNote(t *testing.T) {
	if s := doctorToolNote(ToolCheckResult{Entry: ToolEntry{Name: "chisel", SHA256: "aa"}, Status: ToolMismatch, Actual: "bb"}); s == "" {
		t.Fatal("mismatch note should not be empty")
	}
}
