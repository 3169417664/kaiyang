package main

import (
	"crypto/sha256"
	"encoding/hex"
	"os"
	"path/filepath"
	"testing"
)

func TestManifestParseAndCheck(t *testing.T) {
	dir := t.TempDir()
	tool := filepath.Join(dir, "tools", "chisel")
	if err := os.MkdirAll(filepath.Dir(tool), 0o755); err != nil {
		t.Fatal(err)
	}
	body := []byte("fake-chisel-binary")
	if err := os.WriteFile(tool, body, 0o755); err != nil {
		t.Fatal(err)
	}
	sum := sha256.Sum256(body)
	hexSum := hex.EncodeToString(sum[:])

	mf := filepath.Join(dir, "manifest.json")
	raw := `{"tools":[
		{"name":"chisel","path":"tools/chisel","sha256":"` + hexSum + `","category":"tunnel"},
		{"name":"suo5","path":"tools/suo5","sha256":"","category":"tunnel"}
	]}`
	if err := os.WriteFile(mf, []byte(raw), 0o644); err != nil {
		t.Fatal(err)
	}
	m, err := loadManifest(mf)
	if err != nil {
		t.Fatalf("loadManifest: %v", err)
	}
	if len(m.Tools) != 2 || m.Tools[0].Name != "chisel" {
		t.Fatalf("unexpected manifest: %+v", m)
	}
	if r := checkEntry(m.Tools[0], dir); r.Status != ToolOK {
		t.Fatalf("chisel status = %v, want OK (%+v)", r.Status, r)
	}
	if r := checkEntry(m.Tools[1], dir); r.Status != ToolMissing {
		t.Fatalf("suo5 status = %v, want Missing", r.Status)
	}
	m.Tools[0].SHA256 = "deadbeef"
	if r := checkEntry(m.Tools[0], dir); r.Status != ToolMismatch {
		t.Fatalf("mismatched hash status = %v, want Mismatch", r.Status)
	}
}

func TestManifestMalformed(t *testing.T) {
	p := filepath.Join(t.TempDir(), "bad.json")
	if err := os.WriteFile(p, []byte("{not-json"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := loadManifest(p); err == nil {
		t.Fatal("malformed manifest should return an error")
	}
}
