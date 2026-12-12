package db

// 内网会话子系统持久化（移植自 ARTEX 0.4.8，P0 范围）。
//
// 两张表：
//   - sessions：会话元数据。连接密钥/口令不落这里，统一存 vault，
//     credential_id 指向 credentials.id；启动时从 DB 恢复 alive 会话。
//   - webshell_commands：每次 exec 的命令与输出摘要，作证据/审计链。
//
// 表结构与 db/schema.sql 的 §FUSION-SESSION 段保持一致（两处同步维护）；
// EnsureSessionTables 在启动时执行同一份 DDL，功能自包含、幂等。

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"
)

const sessionSchema = `
CREATE TABLE IF NOT EXISTS sessions (
    id              BIGSERIAL PRIMARY KEY,
    task_id         BIGINT NOT NULL DEFAULT 0,
    asset_id        BIGINT NOT NULL DEFAULT 0,
    name            TEXT NOT NULL DEFAULT '',
    kind            TEXT NOT NULL DEFAULT '',
    url             TEXT NOT NULL DEFAULT '',
    host            TEXT NOT NULL DEFAULT '',
    platform        TEXT NOT NULL DEFAULT 'linux',
    note            TEXT NOT NULL DEFAULT '',
    status          TEXT NOT NULL DEFAULT 'unknown', -- unknown/alive/dead
    credential_id   BIGINT NOT NULL DEFAULT 0,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_used_at    TIMESTAMPTZ,
    last_checked_at TIMESTAMPTZ,
    last_error      TEXT NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS idx_sessions_task ON sessions(task_id, id DESC);
CREATE INDEX IF NOT EXISTS idx_sessions_status ON sessions(status);

CREATE TABLE IF NOT EXISTS webshell_commands (
    id              BIGSERIAL PRIMARY KEY,
    session_id      BIGINT NOT NULL DEFAULT 0,
    task_id         BIGINT NOT NULL DEFAULT 0,
    actor           TEXT NOT NULL DEFAULT '',
    command         TEXT NOT NULL,
    stdout_preview  TEXT NOT NULL DEFAULT '',
    stderr_preview  TEXT NOT NULL DEFAULT '',
    exit_code       INT NOT NULL DEFAULT 0,
    duration_ms     BIGINT NOT NULL DEFAULT 0,
    status          TEXT NOT NULL DEFAULT 'ok',
    error           TEXT NOT NULL DEFAULT '',
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_webshell_commands_session ON webshell_commands(session_id, id DESC);
CREATE INDEX IF NOT EXISTS idx_webshell_commands_task ON webshell_commands(task_id, id DESC);
`

// SessionRecord 是 sessions 行。CredentialID 只在服务端内部使用，不序列化。
type SessionRecord struct {
	ID            int64  `json:"id"`
	TaskID        int64  `json:"task_id"`
	AssetID       int64  `json:"asset_id,omitempty"`
	Name          string `json:"name"`
	Kind          string `json:"kind"`
	URL           string `json:"url"`
	Host          string `json:"host"`
	Platform      string `json:"platform"`
	Note          string `json:"note,omitempty"`
	Status        string `json:"status"`
	HasSecret     bool   `json:"has_secret"`
	CreatedAt     string `json:"created_at,omitempty"`
	UpdatedAt     string `json:"updated_at,omitempty"`
	LastUsedAt    string `json:"last_used_at,omitempty"`
	LastCheckedAt string `json:"last_checked_at,omitempty"`
	LastError     string `json:"last_error,omitempty"`
	CredentialID  int64  `json:"-"`
}

// SessionCreate 是登记会话的输入。
type SessionCreate struct {
	TaskID       int64
	AssetID      int64
	Name         string
	Kind         string
	URL          string
	Host         string
	Platform     string
	Note         string
	Status       string
	CredentialID int64
}

// WebshellCommand 是一次会话命令执行的审计行。
type WebshellCommand struct {
	ID            int64  `json:"id"`
	SessionID     int64  `json:"session_id"`
	TaskID        int64  `json:"task_id"`
	Actor         string `json:"actor"`
	Command       string `json:"command"`
	StdoutPreview string `json:"stdout_preview,omitempty"`
	StderrPreview string `json:"stderr_preview,omitempty"`
	ExitCode      int    `json:"exit_code"`
	DurationMs    int64  `json:"duration_ms"`
	Status        string `json:"status"`
	Error         string `json:"error,omitempty"`
	CreatedAt     string `json:"created_at,omitempty"`
}

// SessionStore 是 sessions / webshell_commands 的存储入口。
type SessionStore struct{ db *DB }

func NewSessionStore(d *DB) *SessionStore { return &SessionStore{db: d} }

// EnsureSessionTables 创建会话表（不存在时）。幂等。
func (d *DB) EnsureSessionTables() error {
	tx, err := d.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback() //nolint:errcheck
	if err := coordinateWithSchemaMigration(tx); err != nil {
		return err
	}
	if _, err := tx.Exec(sessionSchema); err != nil {
		return err
	}
	return tx.Commit()
}

const sessionCols = `id,task_id,asset_id,name,kind,url,host,platform,note,status,credential_id,
created_at,updated_at,last_used_at,last_checked_at,last_error`

func scanSessionRow(row interface{ Scan(...any) error }) (*SessionRecord, error) {
	var x SessionRecord
	var created, updated time.Time
	var used, checked sql.NullTime
	err := row.Scan(&x.ID, &x.TaskID, &x.AssetID, &x.Name, &x.Kind, &x.URL, &x.Host,
		&x.Platform, &x.Note, &x.Status, &x.CredentialID, &created, &updated, &used, &checked, &x.LastError)
	if err != nil {
		return nil, err
	}
	x.HasSecret = x.CredentialID > 0
	x.CreatedAt = created.Format(time.RFC3339)
	x.UpdatedAt = updated.Format(time.RFC3339)
	if used.Valid {
		x.LastUsedAt = used.Time.Format(time.RFC3339)
	}
	if checked.Valid {
		x.LastCheckedAt = checked.Time.Format(time.RFC3339)
	}
	return &x, nil
}

// Create 插入一条会话并返回 id。
func (s *SessionStore) Create(ctx context.Context, in SessionCreate) (int64, error) {
	if in.TaskID <= 0 {
		return 0, errors.New("session: task_id 必填")
	}
	if strings.TrimSpace(in.URL) == "" {
		return 0, errors.New("session: url 必填")
	}
	status := strings.TrimSpace(in.Status)
	if status == "" {
		status = "unknown"
	}
	platform := strings.TrimSpace(in.Platform)
	if platform == "" {
		platform = "linux"
	}
	var id int64
	err := s.db.QueryRowContext(ctx, `INSERT INTO sessions(task_id,asset_id,name,kind,url,host,platform,note,status,credential_id,updated_at)
VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,now()) RETURNING id`,
		in.TaskID, in.AssetID, strings.TrimSpace(in.Name), strings.TrimSpace(in.Kind), strings.TrimSpace(in.URL),
		strings.TrimSpace(in.Host), platform, strings.TrimSpace(in.Note), status, in.CredentialID).Scan(&id)
	return id, err
}

// Get 按 id 取会话；不存在返回 (nil, nil)。
func (s *SessionStore) Get(ctx context.Context, id int64) (*SessionRecord, error) {
	x, err := scanSessionRow(s.db.QueryRowContext(ctx, `SELECT `+sessionCols+` FROM sessions WHERE id=$1`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	return x, err
}

// List 按任务/状态过滤（taskID<=0 表示不过滤任务；status 空表示不过滤）。
func (s *SessionStore) List(ctx context.Context, taskID int64, status string, limit int) ([]SessionRecord, error) {
	if limit <= 0 || limit > 500 {
		limit = 500
	}
	var conds []string
	var args []any
	if taskID > 0 {
		args = append(args, taskID)
		conds = append(conds, fmt.Sprintf("task_id=$%d", len(args)))
	}
	if v := strings.TrimSpace(status); v != "" {
		args = append(args, v)
		conds = append(conds, fmt.Sprintf("status=$%d", len(args)))
	}
	where := ""
	if len(conds) > 0 {
		where = " WHERE " + strings.Join(conds, " AND ")
	}
	args = append(args, limit)
	q := `SELECT ` + sessionCols + ` FROM sessions` + where + fmt.Sprintf(" ORDER BY id DESC LIMIT $%d", len(args))
	rows, err := s.db.QueryContext(ctx, q, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []SessionRecord{}
	for rows.Next() {
		x, err := scanSessionRow(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, *x)
	}
	return out, rows.Err()
}

// UpdateStatus 更新探活结论（status: alive/dead/unknown），写 last_checked_at。
func (s *SessionStore) UpdateStatus(ctx context.Context, id int64, status, errText string) error {
	if status != "alive" && status != "dead" && status != "unknown" {
		return errors.New("session: status 必须是 alive/dead/unknown")
	}
	_, err := s.db.ExecContext(ctx, `UPDATE sessions SET status=$2,last_error=$3,last_checked_at=now(),updated_at=now() WHERE id=$1`,
		id, status, strings.TrimSpace(errText))
	return err
}

// Touch 记录最近一次使用时间。
func (s *SessionStore) Touch(ctx context.Context, id int64) {
	_, _ = s.db.ExecContext(ctx, `UPDATE sessions SET last_used_at=now(),updated_at=now() WHERE id=$1`, id)
}

// SetAsset 绑定/更换会话关联资产。
func (s *SessionStore) SetAsset(ctx context.Context, id, assetID int64) error {
	_, err := s.db.ExecContext(ctx, `UPDATE sessions SET asset_id=$2,updated_at=now() WHERE id=$1`, id, assetID)
	return err
}

// Delete 删除会话及其命令审计（账本按会话级联清理）。
func (s *SessionStore) Delete(ctx context.Context, id int64) error {
	if _, err := s.db.ExecContext(ctx, `DELETE FROM webshell_commands WHERE session_id=$1`, id); err != nil {
		return err
	}
	res, err := s.db.ExecContext(ctx, `DELETE FROM sessions WHERE id=$1`, id)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return sql.ErrNoRows
	}
	return nil
}

// ListAlive 返回 status=alive 的会话（启动恢复用）。
func (s *SessionStore) ListAlive(ctx context.Context) ([]SessionRecord, error) {
	return s.List(ctx, 0, "alive", 500)
}

// RecordCommand 写一次命令执行审计。
func (s *SessionStore) RecordCommand(ctx context.Context, c WebshellCommand) (int64, error) {
	if strings.TrimSpace(c.Command) == "" {
		return 0, errors.New("session: command 为空")
	}
	if c.Status == "" {
		c.Status = "ok"
	}
	var id int64
	err := s.db.QueryRowContext(ctx, `INSERT INTO webshell_commands(session_id,task_id,actor,command,stdout_preview,stderr_preview,exit_code,duration_ms,status,error)
VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10) RETURNING id`,
		c.SessionID, c.TaskID, c.Actor, c.Command, c.StdoutPreview, c.StderrPreview, c.ExitCode, c.DurationMs, c.Status, c.Error).Scan(&id)
	return id, err
}

// ListCommands 返回某会话最近的命令审计。
func (s *SessionStore) ListCommands(ctx context.Context, sessionID int64, limit int) ([]WebshellCommand, error) {
	if limit <= 0 || limit > 500 {
		limit = 200
	}
	rows, err := s.db.QueryContext(ctx, `SELECT id,session_id,task_id,actor,command,stdout_preview,stderr_preview,exit_code,duration_ms,status,error,created_at
FROM webshell_commands WHERE session_id=$1 ORDER BY id DESC LIMIT $2`, sessionID, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []WebshellCommand{}
	for rows.Next() {
		var c WebshellCommand
		var at time.Time
		if err := rows.Scan(&c.ID, &c.SessionID, &c.TaskID, &c.Actor, &c.Command, &c.StdoutPreview,
			&c.StderrPreview, &c.ExitCode, &c.DurationMs, &c.Status, &c.Error, &at); err != nil {
			return nil, err
		}
		c.CreatedAt = at.Format(time.RFC3339)
		out = append(out, c)
	}
	return out, rows.Err()
}
