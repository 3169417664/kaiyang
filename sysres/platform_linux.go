//go:build linux

package sysres

import "syscall"

func platform() string { return "linux" }

// diskUsage 取 path 所在文件系统的总量与可用量。
func diskUsage(path string) (total, free uint64, ok bool) {
	var st syscall.Statfs_t
	if err := syscall.Statfs(path, &st); err != nil {
		return 0, 0, false
	}
	return st.Blocks * uint64(st.Bsize), st.Bavail * uint64(st.Bsize), true
}
