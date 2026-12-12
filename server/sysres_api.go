package server

import (
	"net/http"

	"github.com/3169417664/kaiyang/sysres"
)

// GET /api/system-resources
//
// 仪表盘「系统资源」卡：CPU / 内存 / 磁盘占用 + 主机名与运行时长 + 近一分钟走势。
// 采样在后台协程（5s 一次），本接口只读快照——CPU 占用必须靠两次采样求差，
// 请求时现算只能拿到累计值（采样器见 sysres 包注释）。
//
// 权限：dashboard:read（viewer 也看得到；不含任何凭据）。
func (s *Server) getSystemResources(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, sysres.Current())
}
