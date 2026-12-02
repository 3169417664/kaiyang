package mihomo

import (
	"net"
	"testing"
	"time"
)

// 重启（StrictPort）要等旧进程释放端口，否则会悄悄换端口，代理池条目继续指向
// 旧端口——健康检查「已自动拉起」但出口仍然整条失效。
func TestWaitPortFree(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	port := ln.Addr().(*net.TCPAddr).Port
	if err := waitPortFree(port, 120*time.Millisecond); err == nil {
		t.Fatal("occupied port reported free")
	}
	_ = ln.Close()
	if err := waitPortFree(port, 2*time.Second); err != nil {
		t.Fatalf("port did not become free after close: %v", err)
	}
}
