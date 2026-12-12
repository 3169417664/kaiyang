package server

import (
	"context"
	"log"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/3169417664/kaiyang/kbimporter"
)

const settingKBBundleImported = "kb_bundle_imported"

// initKBBundle 在启动后异步导入随 Release 下发的知识库全量包。
// 路径：KAIYANG_KB_BUNDLE，缺省 <data>/artex-kb/bundle.jsonl；不存在则跳过。
// settings.kb_bundle_imported=done 后不再重复扫描（导入器本身也按 title 去重）。
func (s *Server) initKBBundle() {
	if s == nil || s.m == nil || s.m.pg == nil {
		return
	}
	path := strings.TrimSpace(os.Getenv("KAIYANG_KB_BUNDLE"))
	if path == "" {
		path = filepath.Join(s.dataDir, "artex-kb", "bundle.jsonl")
	}
	if v, _, _ := s.m.pg.GetSetting(settingKBBundleImported); v == "done" {
		return
	}
	if st, err := os.Stat(path); err != nil || st.IsDir() {
		return
	}
	go func() {
		f, err := os.Open(path)
		if err != nil {
			log.Printf("[kb-bundle] 打开 %s 失败: %v", path, err)
			return
		}
		defer f.Close()
		ctx, cancel := context.WithTimeout(context.Background(), 30*time.Minute)
		defer cancel()
		res, err := kbimporter.Import(ctx, s.m.pg, f, kbimporter.BundleSource)
		if err != nil {
			log.Printf("[kb-bundle] 导入中断: %v（已导入 %d，下次启动续跑）", err, res.Imported)
			return
		}
		if err := s.m.pg.SetSetting(settingKBBundleImported, "done"); err != nil {
			log.Printf("[kb-bundle] 标记完成失败: %v", err)
		}
		log.Printf("[kb-bundle] 完成：导入 %d · 跳过 %d · 失败 %d", res.Imported, res.Skipped, res.Failed)
	}()
}
