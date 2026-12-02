package knowledge

import (
	"strings"
	"testing"
	"unicode/utf8"
)

func TestToUTF8Passthrough(t *testing.T) {
	in := "中文 UTF-8 文档"
	if got := toUTF8([]byte(in)); got != in {
		t.Fatalf("valid UTF-8 should pass through, got %q", got)
	}
}

func TestToUTF8ConvertsGBK(t *testing.T) {
	// “中文” in GBK: D6 D0 CE C4.
	gbk := []byte{0xD6, 0xD0, 0xCE, 0xC4}
	if utf8.Valid(gbk) {
		t.Fatal("test fixture is unexpectedly valid UTF-8")
	}
	got := toUTF8(gbk)
	if !utf8.ValidString(got) {
		t.Fatalf("converted text is not valid UTF-8: %q", got)
	}
	if !strings.Contains(got, "中文") {
		t.Fatalf("GBK conversion lost content: %q", got)
	}
}

func TestExtractTextNormalizesTextUploads(t *testing.T) {
	gbk := []byte{0xD6, 0xD0, 0xCE, 0xC4}
	got, err := ExtractText("notes.txt", gbk)
	if err != nil {
		t.Fatalf("ExtractText failed: %v", err)
	}
	if !utf8.ValidString(got) || !strings.Contains(got, "中文") {
		t.Fatalf("text upload was not normalized: %q", got)
	}
}

func TestExtractTextRejectsUnknownTypes(t *testing.T) {
	if _, err := ExtractText("payload.exe", []byte("MZ")); err == nil {
		t.Fatal("unknown extension should be rejected")
	}
}
