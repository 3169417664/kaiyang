// tools-manifest.json：外部工具钉版清单与只读完整性自检。
// sha256 为空 = 未钉（不校验）；不匹配只告警，不阻断启动（允许用户自编译）。
package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"io"
	"log"
	"os"
	"path/filepath"
	"runtime"
	"strings"

	"github.com/3169417664/kaiyang/config"
)

// ToolEntry 是清单里一个外部工具的记录。
type ToolEntry struct {
	Name     string `json:"name"`
	Purpose  string `json:"purpose"`
	Version  string `json:"version"`
	Platform string `json:"platform"`
	SHA256   string `json:"sha256"`
	Path     string `json:"path"`
	Env      string `json:"env"`
	Category string `json:"category"` // tunnel | arsenal | recon
}

// ToolManifest 是 tools-manifest.json 的整体结构。
type ToolManifest struct {
	Tools []ToolEntry `json:"tools"`
}

// manifestPath 解析清单路径：env KAIYANG_TOOLS_MANIFEST > BaseDir()/packaging/tools-manifest.json。
func manifestPath() string {
	if v := strings.TrimSpace(os.Getenv("KAIYANG_TOOLS_MANIFEST")); v != "" {
		return v
	}
	return filepath.Join(config.BaseDir(), "packaging", "tools-manifest.json")
}

// loadManifest 读取并解析清单；文件缺失时返回的 error 满足 os.IsNotExist。
func loadManifest(path string) (*ToolManifest, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var m ToolManifest
	if err := json.Unmarshal(b, &m); err != nil {
		return nil, err
	}
	return &m, nil
}

// ToolStatus 是单个工具的检查结论。
type ToolStatus int

const (
	ToolOK       ToolStatus = iota // 存在；钉了哈希则一致
	ToolUnpinned                   // 存在，未钉哈希
	ToolMissing                    // 缺失
	ToolMismatch                   // 哈希不匹配（只告警）
)

// ToolCheckResult 是单个工具的检查结果。
type ToolCheckResult struct {
	Entry  ToolEntry
	Status ToolStatus
	Path   string
	Actual string
}

// checkEntry 检查单个清单条目。dataDir 是 data 目录；条目 env 已设置时优先。
func checkEntry(e ToolEntry, dataDir string) ToolCheckResult {
	r := ToolCheckResult{Entry: e, Status: ToolMissing}
	p := ""
	if e.Env != "" {
		p = strings.TrimSpace(os.Getenv(e.Env))
	}
	if p == "" {
		p = filepath.Join(dataDir, filepath.FromSlash(e.Path))
	}
	if runtime.GOOS == "windows" && filepath.Ext(p) == "" {
		if _, err := os.Stat(p); os.IsNotExist(err) {
			if _, altErr := os.Stat(p + ".exe"); altErr == nil {
				p += ".exe"
			}
		}
	}
	r.Path = p
	st, err := os.Stat(p)
	if err != nil {
		return r
	}
	want := strings.ToLower(strings.TrimSpace(e.SHA256))
	if st.IsDir() || want == "" {
		r.Status = ToolUnpinned
		return r
	}
	sum, err := fileSHA256(p)
	if err != nil {
		return r
	}
	r.Actual = sum
	if sum == want {
		r.Status = ToolOK
	} else {
		r.Status = ToolMismatch
	}
	return r
}

func fileSHA256(path string) (string, error) {
	f, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer f.Close()
	h := sha256.New()
	if _, err := io.Copy(h, f); err != nil {
		return "", err
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}

// selfCheckTools 在启动时做一次只读清单自检；任何不匹配/缺失只记日志。
func selfCheckTools(dataDir string) {
	m, err := loadManifest(manifestPath())
	if err != nil {
		if !os.IsNotExist(err) {
			log.Printf("[tools] 清单解析失败（跳过自检）: %v", err)
		}
		return
	}
	for _, e := range m.Tools {
		r := checkEntry(e, dataDir)
		switch r.Status {
		case ToolMismatch:
			log.Printf("[tools] %s sha256 不匹配（期望 %s 实际 %s，可能自编译；仅告警）", e.Name, e.SHA256, r.Actual)
		case ToolMissing:
			log.Printf("[tools] %s 缺失（期望 %s；按需补齐）", e.Name, r.Path)
		}
	}
}
