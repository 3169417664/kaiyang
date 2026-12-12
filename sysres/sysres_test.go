package sysres

import (
	"os"
	"runtime"
	"testing"
)

// 采样器必须能自洽：Start 幂等、Current 返回结构完整、历史不超过上限。
func TestSamplerSnapshot(t *testing.T) {
	dir := t.TempDir()
	Start(dir)
	Start(dir) // 幂等：不能起第二个协程，也不能 panic

	s := Current()
	if s.Host.Hostname == "" {
		t.Error("hostname 为空")
	}
	if runtime.GOOS == "linux" {
		if s.CPU.Cores <= 0 {
			t.Errorf("CPU 核数异常: %d", s.CPU.Cores)
		}
		if s.Memory.Total == 0 {
			t.Error("内存总量为 0（/proc/meminfo 读取失败？）")
		}
		if s.Disk.Total == 0 {
			t.Errorf("磁盘总量为 0（statfs %s 失败？）", dir)
		}
		if s.Host.Uptime <= 0 {
			t.Error("uptime 为 0")
		}
		for _, v := range []float64{s.CPU.Percent, s.Memory.Percent, s.Disk.Percent} {
			if v < 0 || v > 100 {
				t.Errorf("百分比越界: %v", v)
			}
		}
	}
	if len(s.History) > historyPoints {
		t.Errorf("历史点数 %d 超过上限 %d", len(s.History), historyPoints)
	}
}

func TestClampPct(t *testing.T) {
	cases := map[float64]float64{-5: 0, 0: 0, 42.5: 42.5, 100: 100, 120: 100}
	for in, want := range cases {
		if got := clampPct(in); got != want {
			t.Errorf("clampPct(%v)=%v want %v", in, got, want)
		}
	}
}

// 读内存：字段解析不能把 kB 当字节（差了 1024 倍会让卡片显示 0.0 GB）。
func TestReadMeminfoUnits(t *testing.T) {
	if runtime.GOOS != "linux" {
		t.Skip("非 Linux")
	}
	total, avail := readMeminfo()
	if total == 0 {
		t.Fatal("MemTotal 解析失败")
	}
	if avail > total {
		t.Fatalf("可用内存 %d 大于总量 %d", avail, total)
	}
	// 常见机器内存至少 64MB；如果这里是 64KB 说明单位乘错了。
	if total < 64<<20 {
		t.Fatalf("内存总量 %d 字节，疑似单位未换算（kB→B）", total)
	}
	if _, err := os.Stat("/proc/self"); err != nil {
		t.Fatal(err)
	}
}
