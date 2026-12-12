// Package kbimporter 导入随 Release 分发的 ARTEX 知识库全量包（bundle.jsonl）。
//
// 包由 scripts/build-kb-bundle.py 从 ARTEX 0.4.8 的 knowledge.db + pocs 生成：
// 每行一条 JSON，content 已把原文与附件拼好。字段含 license/source/kind 等
// 溯源信息；来源统一标为 artex-0.4.8-kb。
package kbimporter

import (
	"bufio"
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"io"
	"strings"

	"github.com/3169417664/kaiyang/db"
)

// BundleSource 是导入后的统一来源标记。
const BundleSource = "artex-0.4.8-kb"

// Record 是 bundle.jsonl 的一行。
type Record struct {
	Code        string `json:"code"`
	Title       string `json:"title"`
	Kind        string `json:"kind"`
	Category    string `json:"category"`
	CVE         string `json:"cve"`
	Component   string `json:"component"`
	Versions    string `json:"versions"`
	Severity    string `json:"severity"`
	Language    string `json:"language"`
	SourceURL   string `json:"source_url"`
	Description string `json:"description"`
	Usage       string `json:"usage"`
	Content     string `json:"content"`
	Path        string `json:"path"`
	Verified    bool   `json:"verified"`
	Note        string `json:"verified_note"`
	Tags        string `json:"tags"`
	License     string `json:"license"`
}

// Result 是导入统计。
type Result struct {
	Imported int `json:"imported"`
	Skipped  int `json:"skipped"`
	Failed   int `json:"failed"`
}

// Import 逐行导入。已存在（同 source+title）跳过；坏行计入 Failed 继续。
func Import(ctx context.Context, pg *db.DB, r io.Reader, source string) (Result, error) {
	var res Result
	if source == "" {
		source = BundleSource
	}
	sc := bufio.NewScanner(r)
	sc.Buffer(make([]byte, 1<<20), 8<<20)
	for sc.Scan() {
		if err := ctx.Err(); err != nil {
			return res, err
		}
		line := strings.TrimSpace(sc.Text())
		if line == "" {
			continue
		}
		var rec Record
		if err := json.Unmarshal([]byte(line), &rec); err != nil {
			res.Failed++
			continue
		}
		if strings.TrimSpace(rec.Title) == "" || strings.TrimSpace(rec.License) == "" {
			res.Failed++
			continue
		}
		var exists bool
		if err := pg.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM knowledge_docs WHERE source=$1 AND title=$2)`, source, rec.Title).Scan(&exists); err != nil {
			if err == sql.ErrNoRows {
				exists = false
			} else {
				res.Failed++
				continue
			}
		}
		if exists {
			res.Skipped++
			continue
		}
		cat := strings.TrimSpace(rec.Category)
		if cat == "" {
			cat = "poc"
		}
		var b strings.Builder
		fmt.Fprintf(&b, "> ARTEX 武器库全量包（直接搬运，未改写）\n> code: %s\n> kind: %s\n> severity: %s\n> language: %s\n> license: %s\n", rec.Code, rec.Kind, rec.Severity, rec.Language, rec.License)
		for _, kv := range [][2]string{{"cve", rec.CVE}, {"component", rec.Component}, {"versions", rec.Versions}, {"source", rec.SourceURL}, {"path", rec.Path}, {"tags", rec.Tags}} {
			if kv[1] != "" {
				fmt.Fprintf(&b, "> %s: %s\n", kv[0], kv[1])
			}
		}
		if rec.Verified {
			fmt.Fprintf(&b, "> verified: true %s\n", rec.Note)
		}
		b.WriteString("\n## 描述\n")
		b.WriteString(rec.Description)
		if rec.Usage != "" {
			b.WriteString("\n\n## 用法\n")
			b.WriteString(rec.Usage)
		}
		if rec.Content != "" {
			b.WriteString("\n\n## 原文\n```\n")
			b.WriteString(rec.Content)
			b.WriteString("\n```\n")
		}
		body := b.String()
		if _, err := pg.AddKnowledgeDoc(&db.KnowledgeDoc{
			Scope: "global", Category: cat, Title: rec.Title, Content: body,
			Source: source, FileName: rec.Code, Bytes: int64(len(body)),
		}); err != nil {
			res.Failed++
			continue
		}
		res.Imported++
		if res.Imported%1000 == 0 {
			fmt.Printf("[kb-bundle] 已导入 %d 条\n", res.Imported)
		}
	}
	return res, sc.Err()
}
