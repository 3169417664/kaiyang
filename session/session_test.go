package session

import (
	"bytes"
	"context"
	"encoding/base64"
	"strings"
	"testing"
	"time"
)

type fakeSession struct {
	id     int64
	closed bool
}

func (f *fakeSession) ID() int64                  { return f.id }
func (f *fakeSession) Kind() string               { return "fake" }
func (f *fakeSession) Test(context.Context) error { return nil }
func (f *fakeSession) Exec(context.Context, string, time.Duration) (string, string, error) {
	return "", "", nil
}
func (f *fakeSession) ReadFile(context.Context, string) ([]byte, error) { return nil, nil }
func (f *fakeSession) WriteFile(context.Context, string, []byte) error  { return nil }
func (f *fakeSession) Close(context.Context) error {
	f.closed = true
	return nil
}

func TestRegistry(t *testing.T) {
	r := NewRegistry()
	a := &fakeSession{id: 1}
	b := &fakeSession{id: 2}
	r.Add(a)
	r.Add(b)
	if got, ok := r.Get(1); !ok || got.ID() != 1 {
		t.Fatalf("Get(1) 失败: %v %v", got, ok)
	}
	if n := len(r.List()); n != 2 {
		t.Fatalf("List 数量 = %d, want 2", n)
	}
	// 同 id 覆盖必须关闭旧会话
	c := &fakeSession{id: 1}
	r.Add(c)
	if !a.closed {
		t.Fatal("同 id 覆盖未关闭旧会话")
	}
	if !r.Remove(2) || !b.closed {
		t.Fatal("Remove 未关闭会话")
	}
	if _, ok := r.Get(2); ok {
		t.Fatal("Remove 后仍能取到会话")
	}
}

func TestSentinelExtract(t *testing.T) {
	m := sentinel{start: "AAAABBBB", end: "CCCCDDDDEEEE"}
	out, ok := m.extract("noise AAAABBBBhello\nworldCCCCDDDDEEEE tail")
	if !ok || out != "hello\nworld" {
		t.Fatalf("extract = %q, %v", out, ok)
	}
	if _, ok := m.extract("only AAAABBBB no end"); ok {
		t.Fatal("缺 end 哨兵不应命中")
	}
	if _, ok := m.extract(""); ok {
		t.Fatal("空串不应命中")
	}
	// end 必须出现在 start 之后：start 前的同名片段不能误配。
	if _, ok := m.extract("CCCCDDDDEEEE AAAABBBB"); ok {
		t.Fatal("end 在 start 之前不应命中")
	}
}

func TestScriptDropRoundTrip(t *testing.T) {
	cmd := `echo "a b" && printf '%s\n' "$(id)"`
	dropped := scriptDrop(cmd)
	if !strings.HasPrefix(dropped, "echo ") || !strings.HasSuffix(dropped, " | base64 -d | sh") {
		t.Fatalf("scriptDrop 形态异常: %s", dropped)
	}
	b64 := strings.TrimSuffix(strings.TrimPrefix(dropped, "echo "), " | base64 -d | sh")
	raw, err := base64.StdEncoding.DecodeString(b64)
	if err != nil {
		t.Fatalf("scriptDrop base64 解码失败: %v", err)
	}
	if string(raw) != cmd {
		t.Fatalf("scriptDrop 往返不一致: %q != %q", raw, cmd)
	}
	if !needsScriptDrop(cmd) {
		t.Fatal("含引号命令应触发 scriptDrop")
	}
	if needsScriptDrop("id") {
		t.Fatal("简单命令不应触发 scriptDrop")
	}
}

func TestEncFrameRoundTrip(t *testing.T) {
	for _, payload := range [][]byte{[]byte("x"), []byte(""), bytes.Repeat([]byte("A"), 300)} {
		f := encFrame(payload)
		if len(f) < 1 || f[0] > encMaxPad {
			t.Fatalf("帧头非法: %v", f)
		}
		got, err := encUnframe(f)
		if err != nil {
			t.Fatalf("unframe: %v", err)
		}
		if !bytes.Equal(got, payload) {
			t.Fatalf("frame 往返不一致: %q != %q", got, payload)
		}
	}
	if _, err := encUnframe([]byte{}); err == nil {
		t.Fatal("空帧应报错")
	}
	if _, err := encUnframe([]byte{10, 1, 2}); err == nil {
		t.Fatal("填充长度越界应报错")
	}
}

func TestEncCryptRoundTrip(t *testing.T) {
	key := bytes.Repeat([]byte{0x42}, 32)
	frame := encFrame([]byte(`{"op":"probe","s":"deadbeef"}`))
	for _, mode := range []string{"gcm", "cbc"} {
		blob, err := encCrypt(key, mode, frame)
		if err != nil {
			t.Fatalf("%s encrypt: %v", mode, err)
		}
		got, err := encDecrypt(key, mode, blob)
		if err != nil {
			t.Fatalf("%s decrypt: %v", mode, err)
		}
		if !bytes.Equal(got, frame) {
			t.Fatalf("%s 往返不一致", mode)
		}
		// 篡改密文必须被认证层拒绝。
		bad := append([]byte(nil), blob...)
		bad[len(bad)/2] ^= 0xff
		if _, err := encDecrypt(key, mode, bad); err == nil {
			t.Fatalf("%s 篡改密文未被拒绝", mode)
		}
	}
	// 错误密钥必须失败。
	other := bytes.Repeat([]byte{0x43}, 32)
	blob, _ := encCrypt(key, "gcm", frame)
	if _, err := encDecrypt(other, "gcm", blob); err == nil {
		t.Fatal("错误密钥解密未被拒绝")
	}
}

func TestPKCS7(t *testing.T) {
	for _, n := range []int{0, 1, 15, 16, 17, 31, 32} {
		p := bytes.Repeat([]byte("z"), n)
		padded := pkcs7Pad(p, 16)
		if len(padded)%16 != 0 || len(padded) <= n {
			t.Fatalf("pad(%d) 长度异常: %d", n, len(padded))
		}
		got, err := pkcs7Unpad(padded, 16)
		if err != nil || !bytes.Equal(got, p) {
			t.Fatalf("unpad(%d) = %q, %v", n, got, err)
		}
	}
	if _, err := pkcs7Unpad([]byte{1, 2, 3}, 16); err == nil {
		t.Fatal("非块整数倍应报错")
	}
}

func TestGenerateShellPHP(t *testing.T) {
	g, err := GenerateShell("php", false, "unit-test")
	if err != nil {
		t.Fatalf("GenerateShell(php): %v", err)
	}
	if g.Lang != "phpenc" {
		t.Fatalf("Lang = %q, want phpenc", g.Lang)
	}
	key, err := base64.StdEncoding.DecodeString(g.KeyB64)
	if err != nil || len(key) != 32 {
		t.Fatalf("KeyB64 非 32 字节 base64: %v len=%d", err, len(key))
	}
	if strings.Contains(g.Content, "{{") || strings.Contains(g.Content, "}}") {
		t.Fatal("渲染后仍残留模板占位")
	}
	if !strings.Contains(g.Content, g.KeyB64) {
		t.Fatal("未混淆马体应包含会话密钥")
	}
	if !strings.Contains(g.Content, "kaiyang-mac-v1") || !strings.Contains(g.Content, "kaiyang-enc-v1") {
		t.Fatal("马体缺少 KAIYANG 协议域分隔串")
	}
	if g.KeyDigest == "" || len(g.KeyDigest) != 16 {
		t.Fatalf("KeyDigest 异常: %q", g.KeyDigest)
	}
	if g.RegisterHint == "" || !strings.Contains(g.RegisterHint, "POST /api/sessions") {
		t.Fatalf("RegisterHint 异常: %q", g.RegisterHint)
	}
	if strings.Contains(g.Filename, "php_enc") || !strings.HasSuffix(g.Filename, ".php") {
		t.Fatalf("文件名未随机化: %q", g.Filename)
	}
}

func TestGenerateShellJSPObfuscatedPHP(t *testing.T) {
	g, err := GenerateShell("jsp", false, "")
	if err != nil {
		t.Fatalf("GenerateShell(jsp): %v", err)
	}
	if g.Lang != "jspenc" || !strings.HasSuffix(g.Filename, ".jsp") {
		t.Fatalf("jsp 产物异常: %+v", g)
	}
	if strings.Contains(g.Content, "{{") {
		t.Fatal("JSP 渲染后仍残留模板占位")
	}

	ob, err := GenerateShell("php", true, "")
	if err != nil {
		t.Fatalf("GenerateShell(php, obfuscate): %v", err)
	}
	if strings.Contains(ob.Content, ob.KeyB64) {
		t.Fatal("混淆后仍存在连续密钥字面量")
	}
	if !strings.Contains(ob.Content, "'.") {
		t.Fatal("混淆后未见字符串拼接变形")
	}

	if _, err := GenerateShell("aspx", false, ""); err == nil {
		t.Fatal("不支持的语言应报错")
	}
}

func TestNewHTTPShellValidation(t *testing.T) {
	if _, err := NewHTTPShell("::not-a-url", "", "php"); err == nil {
		t.Fatal("非法 URL 应报错")
	}
	if _, err := NewHTTPShell("http://x/shell.php", "", "aspx"); err == nil {
		t.Fatal("不支持语言应报错")
	}
	s, err := NewHTTPShell("http://x/shell.php", "", "php")
	if err != nil {
		t.Fatal(err)
	}
	if s.Kind() != "http_php" || s.URL() != "http://x/shell.php" {
		t.Fatalf("构造结果异常: %s %s", s.Kind(), s.URL())
	}
	if s.Secret().Password != "cmd" {
		t.Fatalf("默认口令字段应为 cmd, got %q", s.Secret().Password)
	}
}

func TestRestoreHTTPShellRoundTrip(t *testing.T) {
	orig, err := NewHTTPShell("http://x/shell.jsp", "p@ss", "jsp")
	if err != nil {
		t.Fatal(err)
	}
	orig.SetID(7)
	orig.SetTransport("GET", "c", "gb18030", "windows")
	sec := orig.Secret()
	got, err := RestoreHTTPShell(7, sec)
	if err != nil {
		t.Fatal(err)
	}
	if got.ID() != 7 || got.Method() != "GET" || got.CmdParam() != "c" ||
		got.Encoding() != "gb18030" || got.TargetOS() != "windows" {
		t.Fatalf("恢复参数不一致: %+v", got.Secret())
	}
}
