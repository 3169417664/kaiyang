package main

// kaiyang kb-import：把外部 POC/知识文件导入知识库，并强制记录来源、许可证与
// 脱敏结果。ARTEX 的 knowledge.db/POC 目录含真实目标数据与第三方版权内容，不能
// 直接搬运；这里提供可审计的导入通道，由操作员自己提供合规材料。

import (
	"bufio"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"time"

	"github.com/3169417664/kaiyang/db"
)

var allowedLicenses = map[string]bool{
	"MIT": true, "Apache-2.0": true, "BSD-2-Clause": true, "BSD-3-Clause": true,
	"CC0-1.0": true, "CC-BY-4.0": true, "ISC": true, "MPL-2.0": true,
}

var redactors = []*regexp.Regexp{
	regexp.MustCompile(`AKIA[0-9A-Z]{16}`),
	regexp.MustCompile(`(?i)bearer\s+[A-Za-z0-9._\-]{16,}`),
	regexp.MustCompile(`(?i)(password|passwd|pwd|secret|token)\s*[:=]\s*['"]?[^\s'"]{6,}`),
	regexp.MustCompile(`-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----`),
	regexp.MustCompile(`(?i)(postgres|mysql|mongodb)://[^\s:]+:[^\s@]+@`),
}

// redactSecrets 只替换命中片段，保留键名，便于读者知道这里原来有凭据。
func redactSecrets(s string) (string, int) {
	n := 0
	for _, re := range redactors {
		s = re.ReplaceAllStringFunc(s, func(m string) string {
			n++
			switch {
			case strings.HasPrefix(strings.ToUpper(m), "AKIA"):
				return m[:4] + "…REDACTED"
			case strings.HasPrefix(strings.ToUpper(m), "-----BEGIN"):
				return "-----BEGIN PRIVATE KEY-----…REDACTED…-----END PRIVATE KEY-----"
			case strings.Contains(m, "://"):
				if i := strings.LastIndex(m, "@"); i > 0 {
					return m[:strings.Index(m, "://")+3] + "…REDACTED@" + m[i+1:]
				}
			}
			if i := strings.IndexAny(m, ":="); i > 0 {
				return m[:i+1] + " <REDACTED>"
			}
			return "<REDACTED>"
		})
	}
	return s, n
}

func importable(path, license string, force bool) error {
	ext := strings.ToLower(filepath.Ext(path))
	switch ext {
	case ".md", ".txt", ".json", ".yaml", ".yml", ".http", ".py", ".sh":
	default:
		return fmt.Errorf("不支持的扩展名 %s（支持 md/txt/json/yaml/http/py/sh）", ext)
	}
	if !allowedLicenses[license] && !force {
		return fmt.Errorf("许可证 %q 不在白名单（%s）；确认合规可加 -force", license, licenseList())
	}
	return nil
}

func licenseList() string {
	out := make([]string, 0, len(allowedLicenses))
	for k := range allowedLicenses {
		out = append(out, k)
	}
	sort.Strings(out)
	return strings.Join(out, "/")
}

func runKBImport(args []string) int {
	fs := flag.NewFlagSet("kb-import", flag.ContinueOnError)
	dir := fs.String("dir", "", "待导入目录（递归读取支持的扩展名）")
	source := fs.String("source", "", "来源标识/URL（必填）")
	license := fs.String("license", "", "SPDX 许可证（必填，白名单见帮助）")
	category := fs.String("category", "poc", "知识分类")
	force := fs.Bool("force", false, "许可证不在白名单时仍导入")
	dry := fs.Bool("dry-run", false, "只打印不落库")
	if err := fs.Parse(args); err != nil {
		return 2
	}
	if *dir == "" || *source == "" || *license == "" {
		fmt.Println("用法: kaiyang kb-import -dir <目录> -source <来源> -license <SPDX> [-category poc] [-dry-run] [-force]")
		return 2
	}
	files := []string{}
	err := filepath.WalkDir(*dir, func(p string, d os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.IsDir() {
			return nil
		}
		if importable(p, *license, *force) == nil {
			files = append(files, p)
		}
		return nil
	})
	if err != nil {
		fmt.Fprintf(os.Stderr, "遍历失败: %v\n", err)
		return 1
	}
	sort.Strings(files)
	if len(files) == 0 {
		fmt.Println("没有可导入文件")
		return 0
	}
	var pg *db.DB
	if !*dry {
		dsn, src, derr := db.DSN()
		if derr != nil {
			fmt.Fprintf(os.Stderr, "数据库不可用: %v\n", derr)
			return 1
		}
		pg, err = db.Open(dsn)
		if err != nil {
			fmt.Fprintf(os.Stderr, "连接失败(%s): %v\n", src, err)
			return 1
		}
		defer pg.Close()
	}
	imported, skipped, redacted := 0, 0, 0
	for _, p := range files {
		data, err := os.ReadFile(p)
		if err != nil {
			fmt.Fprintf(os.Stderr, "读取 %s: %v\n", p, err)
			continue
		}
		body, n := redactSecrets(string(data))
		redacted += n
		title := strings.TrimSuffix(filepath.Base(p), filepath.Ext(p))
		header := fmt.Sprintf("> 来源: %s\n> 许可证: %s\n> 原文件: %s\n> 导入: %s\n> 脱敏: %d 处\n\n",
			*source, *license, filepath.Base(p), time.Now().UTC().Format(time.RFC3339), n)
		content := header + body
		if *dry {
			fmt.Printf("DRY %s (%d bytes, 脱敏 %d)\n", p, len(content), n)
			continue
		}
		if existsKnowledgeDoc(pg, *source, title) {
			skipped++
			continue
		}
		if _, err := pg.AddKnowledgeDoc(&db.KnowledgeDoc{
			Scope: "global", Category: *category, Title: title, Content: content,
			Source: *source, FileName: filepath.Base(p), Bytes: int64(len(content)),
		}); err != nil {
			fmt.Fprintf(os.Stderr, "导入 %s: %v\n", p, err)
			continue
		}
		imported++
	}
	fmt.Printf("完成: 导入 %d · 跳过 %d · 脱敏 %d（来源 %s / %s）\n", imported, skipped, redacted, *source, *license)
	return 0
}

func existsKnowledgeDoc(pg *db.DB, source, title string) bool {
	docs, err := pg.ListKnowledgeDocs("global", 0)
	if err != nil {
		return false
	}
	for _, d := range docs {
		if d.Source == source && d.Title == title {
			return true
		}
	}
	return false
}

var _ = bufio.NewReader
