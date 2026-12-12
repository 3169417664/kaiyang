// Package sysres 采集仪表盘「系统资源」卡需要的实时指标：CPU 占用、内存、
// 磁盘、主机名与运行时长，并保留最近一分钟的走势。
//
// 为什么要采样协程而不是每次请求现算：CPU 占用率本质上是**两次采样之间的
// 增量**（/proc/stat 的累计 jiffies 差值），单次读只能拿到累计值。后台每 5 秒
// 采一次，请求时直接读快照——既是准确的增量，也避免把 /proc 读放大到每个前端
// 轮询上。历史长度 = 12 个点（1 分钟），与前端 5 秒刷新对齐。
//
// 只依赖标准库与 /proc：不引入 gopsutil（省一个依赖树），非 Linux 平台返回
// 可用的降级值（内存/磁盘能读就读，CPU 报 0 并在 error 里说明）。
package sysres

import (
	"os"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	sampleInterval = 5 * time.Second
	historyPoints  = 12 // 5s × 12 = 1 分钟
)

// Sample 是一次采样的三个百分比（0–100）。
type Sample struct {
	CPU    float64 `json:"cpu"`
	Memory float64 `json:"memory"`
	Disk   float64 `json:"disk"`
	At     string  `json:"at"`
}

// Snapshot 是给前端的完整视图。
type Snapshot struct {
	Host struct {
		Hostname string `json:"hostname"`
		Uptime   int64  `json:"uptime"` // 秒
		Platform string `json:"platform"`
	} `json:"host"`
	CPU struct {
		Percent float64 `json:"percent"`
		Cores   int     `json:"cores"`
	} `json:"cpu"`
	Memory struct {
		Used    uint64  `json:"used"`
		Total   uint64  `json:"total"`
		Percent float64 `json:"percent"`
	} `json:"memory"`
	Disk struct {
		Free    uint64  `json:"free"`
		Total   uint64  `json:"total"`
		Percent float64 `json:"percent"`
		Path    string  `json:"path"`
	} `json:"disk"`
	History []Sample `json:"history"`
	Error   string   `json:"error,omitempty"`
}

// Sampler 是进程级单例：Start 后每 5 秒采一次，Snapshot 返回最新值 + 走势。
type Sampler struct {
	mu      sync.RWMutex
	snap    Snapshot
	hist    []Sample
	prevCPU cpuTimes
	dataDir string
	once    sync.Once
}

var global = &Sampler{}

// Start 启动全局采样协程（幂等）。dataDir 决定磁盘统计的目标文件系统。
func Start(dataDir string) {
	global.once.Do(func() {
		global.dataDir = dataDir
		global.prevCPU = readCPUTimes()
		global.sampleOnce()
		go global.loop()
	})
}

// Current 返回当前快照（含走势历史）。
func Current() Snapshot {
	global.mu.RLock()
	defer global.mu.RUnlock()
	s := global.snap
	s.History = append([]Sample(nil), global.hist...)
	return s
}

func (s *Sampler) loop() {
	t := time.NewTicker(sampleInterval)
	defer t.Stop()
	for range t.C {
		s.sampleOnce()
	}
}

func (s *Sampler) sampleOnce() {
	now := time.Now()
	snap, smp := s.collect(now)

	s.mu.Lock()
	s.snap = snap
	s.hist = append(s.hist, smp)
	if len(s.hist) > historyPoints {
		s.hist = s.hist[len(s.hist)-historyPoints:]
	}
	s.mu.Unlock()
}

func (s *Sampler) collect(now time.Time) (Snapshot, Sample) {
	var snap Snapshot
	host, _ := os.Hostname()
	snap.Host.Hostname = host
	snap.Host.Platform = platform()
	snap.Host.Uptime = uptimeSeconds()

	// CPU：两次 /proc/stat 的差值
	cur := readCPUTimes()
	if cur.total > s.prevCPU.total {
		dt := cur.total - s.prevCPU.total
		di := cur.idle - s.prevCPU.idle
		snap.CPU.Percent = clampPct(float64(dt-di) / float64(dt) * 100)
	}
	s.prevCPU = cur
	snap.CPU.Cores = cpuCores()

	// 内存
	if total, avail := readMeminfo(); total > 0 {
		used := total - avail
		snap.Memory.Total = total
		snap.Memory.Used = used
		snap.Memory.Percent = clampPct(float64(used) / float64(total) * 100)
	}

	// 磁盘（数据目录所在的文件系统）
	if total, free, ok := diskUsage(s.dataDir); ok && total > 0 {
		snap.Disk.Total = total
		snap.Disk.Free = free
		snap.Disk.Percent = clampPct(float64(total-free) / float64(total) * 100)
		snap.Disk.Path = s.dataDir
	}
	if platform() != "linux" {
		snap.Error = "非 Linux 平台：CPU 占用不可用（缺少 /proc/stat）"
	}

	smp := Sample{CPU: snap.CPU.Percent, Memory: snap.Memory.Percent, Disk: snap.Disk.Percent,
		At: now.Format(time.RFC3339)}
	return snap, smp
}

func clampPct(v float64) float64 {
	if v < 0 {
		return 0
	}
	if v > 100 {
		return 100
	}
	return v
}

// cpuTimes 是 /proc/stat 第一行的累计值（total 含全部时间片，idle 含 iowait）。
type cpuTimes struct{ total, idle uint64 }

func readCPUTimes() cpuTimes {
	b, err := os.ReadFile("/proc/stat")
	if err != nil {
		return cpuTimes{}
	}
	for _, line := range strings.Split(string(b), "\n") {
		if !strings.HasPrefix(line, "cpu ") {
			continue
		}
		f := strings.Fields(line)[1:]
		var total, idle uint64
		for i, v := range f {
			n, _ := strconv.ParseUint(v, 10, 64)
			total += n
			// 第 3、4 列分别是 idle 与 iowait（0 基：idle=index 3, iowait=4）
			if i == 3 || i == 4 {
				idle += n
			}
		}
		return cpuTimes{total: total, idle: idle}
	}
	return cpuTimes{}
}

func cpuCores() int {
	b, err := os.ReadFile("/proc/cpuinfo")
	if err != nil {
		return 0
	}
	n := strings.Count(string(b), "\nprocessor\t")
	// 第一行前面没有换行，补一次
	if strings.HasPrefix(string(b), "processor") {
		n++
	}
	if n == 0 {
		n = 1
	}
	return n
}

func readMeminfo() (total, avail uint64) {
	b, err := os.ReadFile("/proc/meminfo")
	if err != nil {
		return 0, 0
	}
	for _, line := range strings.Split(string(b), "\n") {
		f := strings.Fields(line)
		if len(f) < 2 {
			continue
		}
		v, _ := strconv.ParseUint(f[1], 10, 64)
		switch f[0] {
		case "MemTotal:":
			total = v * 1024
		case "MemAvailable:":
			avail = v * 1024
		}
	}
	return total, avail
}

func uptimeSeconds() int64 {
	if b, err := os.ReadFile("/proc/uptime"); err == nil {
		if f := strings.Fields(string(b)); len(f) > 0 {
			if v, err := strconv.ParseFloat(f[0], 64); err == nil {
				return int64(v)
			}
		}
	}
	return 0
}
