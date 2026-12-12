package tunnel

import (
	"context"
	"encoding/binary"
	"encoding/json"
	"io"
	"net"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/3169417664/kaiyang/db"
	"github.com/3169417664/kaiyang/session"
)

func TestParsePortRange(t *testing.T) {
	cases := []struct {
		in       string
		min, max int
		wantErr  bool
	}{
		{"", 20000, 21000, false},
		{"30000-30010", 30000, 30010, false},
		{" 1 - 2 ", 1, 2, false},
		{"0-10", 0, 0, true},
		{"10-5", 0, 0, true},
		{"65535-65536", 0, 0, true},
		{"abc", 0, 0, true},
	}
	for _, c := range cases {
		min, max, err := ParsePortRange(c.in)
		if c.wantErr {
			if err == nil {
				t.Fatalf("ParsePortRange(%q) 期望错误，得到 %d-%d", c.in, min, max)
			}
			continue
		}
		if err != nil || min != c.min || max != c.max {
			t.Fatalf("ParsePortRange(%q)=%d-%d,%v 期望 %d-%d", c.in, min, max, err, c.min, c.max)
		}
	}
}

func TestAllocatePortSkipsUsedAndUnbindable(t *testing.T) {
	used := map[int]bool{30000: true, 30001: true}
	got, err := AllocatePort(30000, 30003, used, func(p int) bool { return p != 30002 })
	if err != nil || got != 30003 {
		t.Fatalf("AllocatePort=%d,%v 期望 30003", got, err)
	}
	if _, err := AllocatePort(30000, 30003, map[int]bool{30000: true, 30001: true, 30002: true, 30003: true}, nil); err == nil {
		t.Fatal("端口池耗尽应报错")
	}
}

func TestPlanSocksAssemblyAndAuthfile(t *testing.T) {
	dir := t.TempDir()
	used := map[int]bool{}
	p, err := PlanSocks(&PlanOpts{
		TaskID: 7, ViaSessionID: 3, CallbackHost: "10.0.0.5",
		VerifyAddr: "10.0.0.8:445", PortMin: 31000, PortMax: 31010,
		UsedPorts: used, DataDir: dir,
	})
	if err != nil {
		t.Fatal(err)
	}
	if p.Kind != KindSocks || p.Adapter != AdapterChisel || p.ListenPort == 0 || p.SocksPort == 0 {
		t.Fatalf("计划字段不完整: %+v", p)
	}
	if p.ListenPort == p.SocksPort {
		t.Fatal("listen 与 socks 端口不应相同")
	}
	if !used[p.ListenPort] || !used[p.SocksPort] {
		t.Fatal("端口未登记进占用集合")
	}
	wantPlatform := "10.0.0.5:" + strconv.Itoa(p.ListenPort)
	if p.PlatformAddr != wantPlatform {
		t.Fatalf("PlatformAddr=%q 期望 %q", p.PlatformAddr, wantPlatform)
	}
	joined := strings.Join(p.ServerArgs, " ")
	if !strings.Contains(joined, "server") || !strings.Contains(joined, "--reverse") || !strings.Contains(joined, p.AuthFile) {
		t.Fatalf("server 参数不对: %v", p.ServerArgs)
	}
	if strings.Contains(strings.Join(p.ClientArgs, " "), p.AuthPass) {
		t.Fatal("客户端口令不应出现在命令行（应走 AUTH 环境变量）")
	}
	remote := p.ClientArgs[len(p.ClientArgs)-1]
	if remote != "R:127.0.0.1:"+strconv.Itoa(p.SocksPort)+":socks" {
		t.Fatalf("remote spec=%q", remote)
	}
	var auth map[string][]string
	if err := json.Unmarshal([]byte(p.AuthfileContent()), &auth); err != nil {
		t.Fatalf("authfile 不是合法 JSON: %v", err)
	}
	if _, ok := auth[p.AuthUser+":"+p.AuthPass]; !ok {
		t.Fatalf("authfile 缺 user:pass: %v", auth)
	}
	if got := p.EntryAddr(); got != "127.0.0.1:"+strconv.Itoa(p.SocksPort) {
		t.Fatalf("EntryAddr=%q", got)
	}
	if len(p.RollbackSteps()) != 4 {
		t.Fatalf("回滚层数=%d", len(p.RollbackSteps()))
	}
}

func TestPlanPortfwdAssemblyRequiresTarget(t *testing.T) {
	if _, err := PlanPortfwd(&PlanOpts{CallbackHost: "10.0.0.5", PortMin: 1, PortMax: 2}); err == nil {
		t.Fatal("缺 target 应报错")
	}
	p, err := PlanPortfwd(&PlanOpts{
		TaskID: 1, ViaSessionID: 2, CallbackHost: "10.0.0.5",
		TargetHost: "10.1.2.3", TargetPort: 3306,
		PortMin: 32000, PortMax: 32010, UsedPorts: map[int]bool{}, DataDir: t.TempDir(),
	})
	if err != nil {
		t.Fatal(err)
	}
	if p.Kind != KindPortfwd || p.LocalPort == 0 {
		t.Fatalf("计划不完整: %+v", p)
	}
	remote := p.ClientArgs[len(p.ClientArgs)-1]
	if remote != "R:127.0.0.1:"+strconv.Itoa(p.LocalPort)+":10.1.2.3:3306" {
		t.Fatalf("remote spec=%q", remote)
	}
}

func TestSocks5RequestRoundTrip(t *testing.T) {
	req, err := BuildSocks5Request("example.com", 443)
	if err != nil {
		t.Fatal(err)
	}
	if req[0] != 0x05 || req[1] != 0x01 || req[3] != 0x03 || req[4] != byte(len("example.com")) {
		t.Fatalf("域名请求编码错误: %v", req)
	}
	if binary.BigEndian.Uint16(req[len(req)-2:]) != 443 {
		t.Fatal("端口编码错误")
	}
	ipReq, _ := BuildSocks5Request("10.1.2.3", 8080)
	if ipReq[3] != 0x01 || net.IP(ipReq[4:8]).String() != "10.1.2.3" {
		t.Fatalf("IPv4 请求编码错误: %v", ipReq)
	}
	if ok, code := ParseSocks5Reply([]byte{0x05, 0x00}); !ok || code != 0 {
		t.Fatal("成功应答解析错误")
	}
	if ok, _ := ParseSocks5Reply([]byte{0x05, 0x05}); ok {
		t.Fatal("失败应答不应判成功")
	}
	up, err := BuildSocks5UserPass("u", "p")
	if err != nil || !ParseSocks5UserPassReply([]byte{0x01, 0x00}) {
		t.Fatal("user/pass 编码/解析错误")
	}
	_ = up
}

func TestDialSocks5ThroughFakeServer(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	go serveFakeSocks(ln, false, "u", "p")
	if err := DialSocks5(ln.Addr().String(), "target.internal:445", 2*time.Second); err != nil {
		t.Fatalf("DialSocks5: %v", err)
	}
}

func TestProbeCmdAndParseTCP(t *testing.T) {
	cmd := ProbeCmd("tcp", "T1", "10.0.0.1:443")
	for _, want := range []string{"KAIYANG_T1_OK", "/dev/tcp/10.0.0.1/443"} {
		if !strings.Contains(cmd, want) {
			t.Fatalf("探针命令缺 %q: %s", want, cmd)
		}
	}
	state, found := ParseTCPOutput("T1", "xxx KAIYANG_T1_OK_REFUSED yyy")
	if !found || state != TCPRefused {
		t.Fatalf("refused 解析=%v,%v", state, found)
	}
	state, _ = ParseTCPOutput("T1", "KAIYANG_T1_OK")
	if state != TCPConnected {
		t.Fatalf("connected 解析=%v", state)
	}
	if r := ProbeAddrs("10.0.0.1", "20000-21000"); len(r) < 4 {
		t.Fatalf("ProbeAddrs=%v", r)
	}
}

func TestSelectSuo5Payload(t *testing.T) {
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "payload.jsp"), []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "payload.php"), []byte("y"), 0o600); err != nil {
		t.Fatal(err)
	}
	f, n, err := SelectSuo5Payload(dir, "php")
	if err != nil || n != "payload.php" || !strings.HasSuffix(f, "payload.php") {
		t.Fatalf("SelectSuo5Payload=%q,%q,%v", f, n, err)
	}
}

// ── 部署闭环（假 store/session/process，不依赖真实 chisel） ──────────────

type memStore struct {
	mu   sync.Mutex
	next int64
	rows map[int64]*db.TunnelRecord
}

func newMemStore() *memStore { return &memStore{rows: map[int64]*db.TunnelRecord{}} }

func (s *memStore) Create(_ context.Context, rec *db.TunnelRecord) (int64, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.next++
	cp := *rec
	cp.ID = s.next
	s.rows[cp.ID] = &cp
	return cp.ID, nil
}
func (s *memStore) Get(_ context.Context, id int64) (*db.TunnelRecord, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if r, ok := s.rows[id]; ok {
		cp := *r
		return &cp, nil
	}
	return nil, nil
}
func (s *memStore) UpdateState(_ context.Context, id int64, state, errMsg string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if r, ok := s.rows[id]; ok {
		r.State, r.Error = state, errMsg
	}
	return nil
}
func (s *memStore) UpdateDeployParams(_ context.Context, id int64, pid int, params json.RawMessage) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if r, ok := s.rows[id]; ok {
		r.RemotePID = pid
		r.DeployParams = append(json.RawMessage(nil), params...)
	}
	return nil
}
func (s *memStore) ListByTask(_ context.Context, taskID int64) ([]*db.TunnelRecord, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := []*db.TunnelRecord{}
	for _, r := range s.rows {
		if r.TaskID == taskID {
			cp := *r
			out = append(out, &cp)
		}
	}
	return out, nil
}
func (s *memStore) ListActive(_ context.Context) ([]*db.TunnelRecord, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := []*db.TunnelRecord{}
	for _, r := range s.rows {
		if r.State != db.TunnelStopped {
			cp := *r
			out = append(out, &cp)
		}
	}
	return out, nil
}
func (s *memStore) Delete(_ context.Context, id int64) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.rows, id)
	return nil
}

type fakeSession struct {
	id   int64
	kind string
	mu   sync.Mutex
	cmds []string
}

func (f *fakeSession) ID() int64                  { return f.id }
func (f *fakeSession) Kind() string               { return f.kind }
func (f *fakeSession) Test(context.Context) error { return nil }
func (f *fakeSession) Exec(_ context.Context, cmd string, _ time.Duration) (string, string, error) {
	f.mu.Lock()
	f.cmds = append(f.cmds, cmd)
	f.mu.Unlock()
	switch {
	case strings.Contains(cmd, "KAIYANG_DL_OK"):
		return "KAIYANG_DL_OK\n", "", nil
	case strings.Contains(cmd, "KAIYANG_CHMOD_OK"):
		return "KAIYANG_CHMOD_OK\n", "", nil
	case strings.Contains(cmd, "KAIYANG_PID="):
		return "KAIYANG_PID=4242\n", "", nil
	case strings.Contains(cmd, "KAIYANG_PRE_OK"):
		return "KAIYANG_PRE_OK\n", "", nil
	}
	return "", "", nil
}
func (f *fakeSession) ReadFile(context.Context, string) ([]byte, error) { return nil, nil }
func (f *fakeSession) WriteFile(context.Context, string, []byte) error  { return nil }
func (f *fakeSession) Close(context.Context) error                      { return nil }

type fakeSource struct{ s session.Session }

func (f fakeSource) Get(id int64) (session.Session, bool) { return f.s, f.s != nil }

type fakeProc struct {
	mu     sync.Mutex
	pid    int
	killed bool
	exited bool
	ln     net.Listener
}

func (p *fakeProc) PID() int { return p.pid }
func (p *fakeProc) Kill() error {
	p.mu.Lock()
	p.killed = true
	ln := p.ln
	p.mu.Unlock()
	if ln != nil {
		_ = ln.Close()
	}
	return nil
}
func (p *fakeProc) Exited() bool {
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.exited
}

func TestDeployVerifyAndTeardown(t *testing.T) {
	dir := t.TempDir()
	bin := filepath.Join(dir, "chisel")
	if err := os.WriteFile(bin, []byte("#!/bin/sh\n"), 0o700); err != nil {
		t.Fatal(err)
	}
	fs := &fakeSession{id: 3, kind: "http_phpcmd"}
	st := newMemStore()

	// 计划先生成，拿到真实 socks 端口后 fake process 在该端口起 socks 服务。
	plan, err := PlanSocks(&PlanOpts{
		TaskID: 7, ViaSessionID: 3, CallbackHost: "127.0.0.1",
		VerifyAddr: "target.internal:445", PortMin: 33000, PortMax: 33100,
		UsedPorts: map[int]bool{}, CanListen: CanListen, DataDir: dir,
	})
	if err != nil {
		t.Fatal(err)
	}
	plan.DownloadURL = "http://platform/chisel" // 走目标侧下载，免 ReadFile 二进制

	var proc *fakeProc
	start := func(path string, args []string, logPath string) (PlatformProcess, error) {
		_ = os.WriteFile(logPath, nil, 0o600)
		ln, lerr := net.Listen("tcp", "127.0.0.1:"+strconv.Itoa(plan.SocksPort))
		if lerr != nil {
			return nil, lerr
		}
		go serveFakeSocks(ln, false, "", "")
		proc = &fakeProc{pid: 5150, ln: ln}
		return proc, nil
	}
	m, err := NewManager(Options{
		Store: st, Sessions: fakeSource{s: fs}, ChiselPath: bin,
		DataDir: dir, StartProcess: start,
	})
	if err != nil {
		t.Fatal(err)
	}
	m.StartupWait = 0
	m.CallbackWait = 2 * time.Second
	m.DialEvery = 10 * time.Millisecond
	m.VerifyTimeout = 2 * time.Second

	rec, err := m.Deploy(context.Background(), plan)
	if err != nil {
		t.Fatalf("Deploy: %v（commands=%v）", err, fs.cmds)
	}
	if rec.State != db.TunnelAlive || rec.RemotePID != 4242 {
		t.Fatalf("台账状态=%s pid=%d", rec.State, rec.RemotePID)
	}
	var saved Plan
	if err := json.Unmarshal(rec.DeployParams, &saved); err != nil || saved.SocksPort != plan.SocksPort || saved.RemotePID != 4242 {
		t.Fatalf("deploy_params 未完整持久化: %+v %v", saved, err)
	}
	if !proc.Exited() == false && proc.killed {
		t.Fatal("不应提前 kill")
	}

	rep, err := m.Probe(context.Background(), rec.ID)
	if err != nil {
		t.Fatal(err)
	}
	if !rep.EntryOK || !rep.DecisiveOK {
		t.Fatalf("探活失败: %+v", rep)
	}

	if err := m.Teardown(context.Background(), rec.ID); err != nil {
		t.Fatal(err)
	}
	if !proc.killed {
		t.Fatal("teardown 未杀平台进程")
	}
	after, _ := st.Get(context.Background(), rec.ID)
	if after == nil || after.State != db.TunnelStopped {
		t.Fatalf("teardown 后状态=%+v", after)
	}
	if err := m.Teardown(context.Background(), rec.ID); err != nil {
		t.Fatalf("teardown 应幂等: %v", err)
	}
}

func TestDeployServerExitRollsBack(t *testing.T) {
	dir := t.TempDir()
	bin := filepath.Join(dir, "chisel")
	if err := os.WriteFile(bin, []byte("x"), 0o700); err != nil {
		t.Fatal(err)
	}
	st := newMemStore()
	m, err := NewManager(Options{
		Store: st, Sessions: fakeSource{s: &fakeSession{id: 1, kind: "http_php"}},
		ChiselPath: bin, DataDir: dir,
		StartProcess: func(string, []string, string) (PlatformProcess, error) {
			return &fakeProc{pid: 9, exited: true}, nil
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	m.StartupWait = 0
	p, err := PlanSocks(&PlanOpts{
		TaskID: 1, ViaSessionID: 1, CallbackHost: "127.0.0.1",
		PortMin: 33200, PortMax: 33300, UsedPorts: map[int]bool{}, DataDir: dir,
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := m.Deploy(context.Background(), p); err == nil {
		t.Fatal("server 秒退应部署失败")
	}
	recs, _ := st.ListByTask(context.Background(), 1)
	if len(recs) != 0 {
		t.Fatalf("失败回滚应删台账行，剩 %d", len(recs))
	}
}

// serveFakeSocks 是一个最小 SOCKS5 服务端：no-auth（或 user/pass），CONNECT
// 一律成功应答并关闭。只用于验证客户端握手/请求编码。
func serveFakeSocks(ln net.Listener, auth bool, user, pass string) {
	for {
		c, err := ln.Accept()
		if err != nil {
			return
		}
		go func(c net.Conn) {
			defer c.Close()
			_ = c.SetDeadline(time.Now().Add(3 * time.Second))
			hdr := make([]byte, 2)
			if _, err := io.ReadFull(c, hdr); err != nil || hdr[0] != 0x05 {
				return
			}
			methods := make([]byte, int(hdr[1]))
			if _, err := io.ReadFull(c, methods); err != nil {
				return
			}
			method := byte(0x00)
			if auth {
				method = 0x02
			}
			_, _ = c.Write([]byte{0x05, method})
			if auth {
				ab := make([]byte, 2)
				if _, err := io.ReadFull(c, ab); err != nil {
					return
				}
				u := make([]byte, int(ab[1]))
				if _, err := io.ReadFull(c, u); err != nil {
					return
				}
				pl := make([]byte, 1)
				if _, err := io.ReadFull(c, pl); err != nil {
					return
				}
				p := make([]byte, int(pl[0]))
				if _, err := io.ReadFull(c, p); err != nil {
					return
				}
				if string(u) != user || string(p) != pass {
					_, _ = c.Write([]byte{0x01, 0x01})
					return
				}
				_, _ = c.Write([]byte{0x01, 0x00})
			}
			head := make([]byte, 4)
			if _, err := io.ReadFull(c, head); err != nil {
				return
			}
			var skip int
			switch head[3] {
			case 0x01:
				skip = 4
			case 0x03:
				l := make([]byte, 1)
				if _, err := io.ReadFull(c, l); err != nil {
					return
				}
				skip = int(l[0])
			case 0x04:
				skip = 16
			default:
				return
			}
			if _, err := io.ReadFull(c, make([]byte, skip+2)); err != nil {
				return
			}
			_, _ = c.Write([]byte{0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0})
		}(c)
	}
}
