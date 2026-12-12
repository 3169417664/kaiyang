//go:build !linux

package sysres

import "runtime"

func platform() string { return runtime.GOOS }

// diskUsage 在非 Linux 平台暂不实现：返回 ok=false，前端显示 0 而不是假数据。
// （Windows/macOS 的可用磁盘查询要走 syscall.GetDiskFreeSpaceEx / Statfs，
// 各自有坑；仪表盘在非 Linux 上只展示内存与主机信息足够判断。）
func diskUsage(string) (uint64, uint64, bool) { return 0, 0, false }
