package main

// kaiyang kb-import-artex：直接搬运 ARTEX 0.4.8 的 knowledge.db/POC 武器库到
// KAIYANG 知识库（不做许可证门禁，来源写死 ARTEX，便于事后追溯）。
//
// 原文（description/usage/content）逐字保留；pocs 目录下的同 code 附件以
// "附件" 段追加（单文件上限 256KB）。真实目标数据/凭据会原样带进来。

import (
	"database/sql"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"

	_ "modernc.org/sqlite"

	"github.com/3169417664/kaiyang/db"
)

const artexSource = "artex-0.4.8-kb"

func runKBImportArtex(args []string) int {
	fs := flag.NewFlagSet("kb-import-artex", flag.ContinueOnError)
	dbPath := fs.String("db", "", "ARTEX knowledge.db 路径")
	pocsDir := fs.String("pocs", "", "ARTEX pocs 目录（可选；同 code 附件会追加正文）")
	limit := fs.Int("limit", 0, "最多导入条数（0=全部）")
	dry := fs.Bool("dry-run", false, "只统计不写库")
	if err := fs.Parse(args); err != nil {
		return 2
	}
	if *dbPath == "" {
		fmt.Println("用法: kaiyang kb-import-artex -db <knowledge.db> [-pocs <pocs目录>] [-limit N] [-dry-run]")
		return 2
	}
	sq, err := sql.Open("sqlite", "file:"+filepath.ToSlash(*dbPath)+"?mode=ro")
	if err != nil {
		fmt.Fprintf(os.Stderr, "打开 knowledge.db 失败: %v\n", err)
		return 1
	}
	defer sq.Close()
	q := `SELECT code,title,kind,category,cve,component,versions,severity,language,source_url,description,usage,content,path,verified,verified_note,tags FROM poc ORDER BY id`
	if *limit > 0 {
		q += fmt.Sprintf(" LIMIT %d", *limit)
	}
	rows, err := sq.Query(q)
	if err != nil {
		fmt.Fprintf(os.Stderr, "查询失败: %v\n", err)
		return 1
	}
	defer rows.Close()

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
	imported, skipped, attachments := 0, 0, 0
	for rows.Next() {
		var code, title, kind, category, cve, component, versions, severity, language, sourceURL, desc, usage, content, path, tags string
		var verified int
		var note sql.NullString
		if err := rows.Scan(&code, &title, &kind, &category, &cve, &component, &versions, &severity, &language, &sourceURL, &desc, &usage, &content, &path, &verified, &note, &tags); err != nil {
			fmt.Fprintf(os.Stderr, "扫描行失败: %v\n", err)
			continue
		}
		var b strings.Builder
		fmt.Fprintf(&b, "> ARTEX 武器库原文（直接搬运，未改写）\n> code: %s\n> kind: %s\n> severity: %s\n> language: %s\n", code, kind, severity, language)
		if cve != "" {
			fmt.Fprintf(&b, "> cve: %s\n", cve)
		}
		if component != "" {
			fmt.Fprintf(&b, "> component: %s\n", component)
		}
		if versions != "" {
			fmt.Fprintf(&b, "> versions: %s\n", versions)
		}
		if sourceURL != "" {
			fmt.Fprintf(&b, "> source: %s\n", sourceURL)
		}
		if path != "" {
			fmt.Fprintf(&b, "> path: %s\n", path)
		}
		if tags != "" {
			fmt.Fprintf(&b, "> tags: %s\n", tags)
		}
		if verified != 0 {
			fmt.Fprintf(&b, "> verified: true %s\n", note.String)
		}
		b.WriteString("\n## 描述\n")
		b.WriteString(desc)
		if usage != "" {
			b.WriteString("\n\n## 用法\n")
			b.WriteString(usage)
		}
		if content != "" {
			b.WriteString("\n\n## 原文\n```\n")
			b.WriteString(content)
			b.WriteString("\n```\n")
		}
		if *pocsDir != "" && code != "" {
			dir := filepath.Join(*pocsDir, code)
			if entries, e := os.ReadDir(dir); e == nil {
				files := make([]string, 0, len(entries))
				for _, en := range entries {
					if !en.IsDir() {
						files = append(files, en.Name())
					}
				}
				sort.Strings(files)
				for _, name := range files {
					data, e := os.ReadFile(filepath.Join(dir, name))
					if e != nil {
						continue
					}
					if len(data) > 256<<10 {
						data = data[:256<<10]
					}
					fmt.Fprintf(&b, "\n### 附件 %s\n```\n%s\n```\n", name, string(data))
					attachments++
				}
			}
		}
		body := b.String()
		cat := strings.TrimSpace(category)
		if cat == "" {
			cat = "poc"
		}
		if *dry {
			imported++
			continue
		}
		if existsKnowledgeDoc(pg, artexSource, title) {
			skipped++
			continue
		}
		if _, err := pg.AddKnowledgeDoc(&db.KnowledgeDoc{
			Scope: "global", Category: cat, Title: title, Content: body,
			Source: artexSource, FileName: code, Bytes: int64(len(body)),
		}); err != nil {
			fmt.Fprintf(os.Stderr, "导入 %s: %v\n", code, err)
			continue
		}
		imported++
		if imported%500 == 0 {
			fmt.Printf("… 已导入 %d\n", imported)
		}
	}
	fmt.Printf("完成: 导入 %d · 跳过 %d · 附件 %d\n", imported, skipped, attachments)
	return 0
}
