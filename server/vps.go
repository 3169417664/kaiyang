package server

// 红队 VPS（跳板 / 监听宿主）——移植自 ARTEX 0.4.8（老魏二开），按 KAIYANG 的
// 工具注入方式改造：
//
//   - SSH 私钥/口令平台托管，只存 vps_hosts 表，接口一律掩码回传；
//   - agent 经 vps_exec 工具执行命令，凭据解析留在 server（见 Server.registerVPS）；
//   - 主机密钥 TOFU：首次连接记进 <data>/vps_known_hosts，之后必须一致，避免
//     中间人冒充跳板机拿到 root 口令与全部远端命令（原实现是 InsecureIgnore）。
//
// 与 ARTEX 的差异：KAIYANG 没有 config.CallbackAddr / 全局出口代理的 VPS 优先
// 语义，所以这里只实现「SSH 跳板执行 + 台账探活」；kind=socks5 的出口列保留在
// 表里，等接出口代理时再用。

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/3169417664/kaiyang/agent"
	"github.com/3169417664/kaiyang/db"
	"github.com/3169417664/kaiyang/notify"
	actool "github.com/Autumn-27/norma/tool"
	"golang.org/x/crypto/ssh"
	"golang.org/x/crypto/ssh/knownhosts"
)

// ---- 密钥掩码：与 notify 渠道同一套前缀语义 ----

func vpsMaskKey(k string) string {
	k = strings.TrimSpace(k)
	if k == "" {
		return ""
	}
	// PEM 尾 6 位全是横线、毫无辨识度，所以显示【公钥指纹】(SHA256:xxxx，与
	// ssh-keygen -lf 一致)——操作员据此能认出"托管的是哪把"，指纹不含私钥材料。
	if sg, err := ssh.ParsePrivateKey([]byte(k)); err == nil {
		sum := sha256.Sum256(sg.PublicKey().Marshal())
		fp := base64.RawStdEncoding.EncodeToString(sum[:])
		if len(fp) > 12 {
			fp = fp[:12]
		}
		return notify.MaskedPrefix + " SHA256:" + fp
	}
	tail := k
	if len(tail) > 6 {
		tail = tail[len(tail)-6:]
	}
	return notify.MaskedPrefix + ":…" + tail
}

// vpsKeyIsMasked 判定回传值是不是掩码（是 → 表示"保留原有凭据"，不覆盖）。
func vpsKeyIsMasked(v string) bool {
	return strings.HasPrefix(strings.TrimSpace(v), notify.MaskedPrefix)
}

// vpsMaskPassword 口令不给任何尾位提示，只回"已托管"。
func vpsMaskPassword(pw string) string {
	if strings.TrimSpace(pw) == "" {
		return ""
	}
	return notify.MaskedPrefix
}

// vpsDTO 是对外形状：私钥/口令只给掩码 + 是否有值，原文不出这个函数。
func vpsDTO(v *db.VPSHost) map[string]any {
	return map[string]any{
		"id":                 v.ID,
		"kind":               vpsKind(v),
		"label":              v.Label,
		"host":               v.Host,
		"port":               v.Port,
		"user":               v.User,
		"ssh_key_masked":     vpsMaskKey(v.SSHKey),
		"has_key":            strings.TrimSpace(v.SSHKey) != "",
		"password_masked":    vpsMaskPassword(v.SSHPassword),
		"has_password":       strings.TrimSpace(v.SSHPassword) != "",
		"key_path":           v.KeyPath,
		"note":               v.Note,
		"prefer_callback":    v.PreferCallback,
		"enabled":            v.Enabled,
		"last_check_at":      v.LastCheckAt.Format(time.RFC3339),
		"last_check_ok":      v.LastCheckOK,
		"last_check_msg":     v.LastCheckMsg,
		"has_socks_password": strings.TrimSpace(v.SocksPassword) != "",
	}
}

// ---- SSH 执行 ----

// vpsSigner 取登录私钥：优先密钥文件路径，其次托管的私钥原文；都没有 → (nil,nil)。
func (s *Server) vpsSigner(v *db.VPSHost) (ssh.Signer, error) {
	if p := strings.TrimSpace(v.KeyPath); p != "" {
		b, err := os.ReadFile(p)
		if err != nil {
			return nil, fmt.Errorf("读密钥文件失败(%s)：%w", p, err)
		}
		sg, err := ssh.ParsePrivateKey(b)
		if err != nil {
			return nil, fmt.Errorf("解析密钥文件失败(%s)：%w", p, err)
		}
		return sg, nil
	}
	if k := strings.TrimSpace(v.SSHKey); k != "" {
		sg, err := ssh.ParsePrivateKey([]byte(k))
		if err != nil {
			return nil, fmt.Errorf("解析托管的私钥失败（需要 OpenSSH 格式且无口令）：%w", err)
		}
		return sg, nil
	}
	return nil, nil
}

// vpsAuthMethods 组装 SSH 认证：私钥优先，口令作为备选。
func (s *Server) vpsAuthMethods(v *db.VPSHost) ([]ssh.AuthMethod, error) {
	var methods []ssh.AuthMethod
	sg, err := s.vpsSigner(v)
	if err != nil {
		return nil, err
	}
	if sg != nil {
		methods = append(methods, ssh.PublicKeys(sg))
	}
	if pw := v.SSHPassword; pw != "" {
		methods = append(methods, ssh.Password(pw))
	}
	if len(methods) == 0 {
		return nil, errors.New("这台 VPS 没有可用凭据：在「系统配置 → VPS」里粘贴 SSH 私钥、或填登录口令/密钥文件路径")
	}
	if vpsKind(v) == vpsKindSocks5 {
		return nil, errors.New("「" + vpsLabel(v) + "」是 SOCKS5 出口代理，没有 shell 可执行（vps_exec 只走 SSH 跳板）")
	}
	return methods, nil
}

// vpsRun 在指定 VPS 上执行一条命令，返回合并输出与退出码。
// 非零退出码属于业务结果（照常返回输出），只有连不上/超时才当错误。
func (s *Server) vpsRun(ctx context.Context, v *db.VPSHost, cmd string, timeout time.Duration) (string, int, error) {
	auth, err := s.vpsAuthMethods(v)
	if err != nil {
		return "", -1, err
	}
	cfg := &ssh.ClientConfig{
		User:            v.User,
		Auth:            auth,
		HostKeyCallback: s.vpsHostKeyCallback(),
		Timeout:         15 * time.Second,
	}
	client, err := ssh.Dial("tcp", net.JoinHostPort(v.Host, strconv.Itoa(v.Port)), cfg)
	if err != nil {
		return "", -1, fmt.Errorf("SSH 连接 %s@%s:%d 失败：%w", v.User, v.Host, v.Port, err)
	}
	defer client.Close()

	type res struct {
		out []byte
		err error
	}
	done := make(chan res, 1)
	go func() {
		sess, err := client.NewSession()
		if err != nil {
			done <- res{nil, err}
			return
		}
		defer sess.Close()
		b, err := sess.CombinedOutput(cmd)
		done <- res{b, err}
	}()
	select {
	case <-ctx.Done():
		_ = client.Close()
		return "", -1, fmt.Errorf("vps_exec 被取消或超时（%v）：%w", timeout, ctx.Err())
	case r := <-done:
		code := 0
		if r.err != nil {
			var exit *ssh.ExitError
			if errors.As(r.err, &exit) {
				code = exit.ExitStatus()
			} else {
				return string(r.out), -1, r.err
			}
		}
		return string(r.out), code, nil
	}
}

// ---- 类型归一 ----

const (
	vpsKindSSH    = "ssh"
	vpsKindSocks5 = "socks5"
)

func vpsKind(v *db.VPSHost) string {
	if v == nil {
		return vpsKindSSH
	}
	if strings.TrimSpace(v.Kind) == vpsKindSocks5 {
		return vpsKindSocks5
	}
	return vpsKindSSH
}

func vpsLabel(v *db.VPSHost) string {
	if v == nil {
		return ""
	}
	if strings.TrimSpace(v.Label) != "" {
		return v.Label
	}
	return v.Host
}

// ---- 注册：把 vps_exec 的凭据解析注入 agent ----

// registerVPS 注入 VPS 执行实现。DB 未就绪时跳过（工具会报"未启用"）。
func (s *Server) registerVPS() {
	if s.m == nil || s.m.pg == nil {
		return
	}
	pg := s.m.pg
	agent.SetVPSRunner(func(ctx context.Context, ref, command string, timeout time.Duration) (string, error) {
		v, err := pg.FindVPS(ref)
		if err != nil {
			return "", fmt.Errorf("查 VPS 失败: %w", err)
		}
		if v == nil {
			if strings.TrimSpace(ref) == "" {
				return "", errors.New("没有唯一的可用 VPS（未登记或登记了多台）：先在「系统配置 → VPS」登记，或在 vps 参数里指名")
			}
			return "", fmt.Errorf("找不到名为 %q 的 VPS（或它已被停用）", ref)
		}
		if vpsKind(v) == vpsKindSocks5 {
			return "", fmt.Errorf("「%s」是 SOCKS5 出口代理，没有 shell 可执行", vpsLabel(v))
		}
		log.Printf("[vps] 在 %s（%s@%s:%d）执行: %s", v.Label, v.User, v.Host, v.Port, truncateForLog(command, 200))
		out, code, err := s.vpsRun(ctx, v, command, timeout)
		if err != nil {
			return "", err
		}
		b, _ := json.Marshal(map[string]any{
			"vps": vpsLabel(v), "host": v.Host, "exit_code": code, "output": out,
		})
		return string(b), nil
	})
	log.Printf("[vps] VPS 跳板已接入（vps_exec）")
}

func truncateForLog(s string, n int) string {
	s = strings.ReplaceAll(s, "\n", " ")
	if len(s) > n {
		return s[:n] + "…"
	}
	return s
}

// ---- HTTP 接口 ----

func (s *Server) listVPS(w http.ResponseWriter, r *http.Request) {
	pg := s.pg(w)
	if pg == nil {
		return
	}
	rows, err := pg.ListVPS()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	out := make([]map[string]any, 0, len(rows))
	for _, v := range rows {
		out = append(out, vpsDTO(v))
	}
	writeJSON(w, http.StatusOK, map[string]any{"vps": out})
}

type vpsReq struct {
	Kind           string
	Label          string
	Host           string
	Port           int
	User           string
	SSHKey         string
	SSHPassword    string
	KeyPath        string
	Note           string
	PreferCallback bool
	Enabled        *bool
}

func (s *Server) createVPS(w http.ResponseWriter, r *http.Request) {
	pg := s.pg(w)
	if pg == nil {
		return
	}
	var req struct {
		Kind           string `json:"kind"`
		Label          string `json:"label"`
		Host           string `json:"host"`
		Port           int    `json:"port"`
		User           string `json:"user"`
		SSHKey         string `json:"ssh_key"`
		SSHPassword    string `json:"ssh_password"`
		KeyPath        string `json:"key_path"`
		Note           string `json:"note"`
		PreferCallback bool   `json:"prefer_callback"`
		Enabled        *bool  `json:"enabled"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	}
	v, err := buildVPSFromRequest(nil, vpsReq{
		Kind: req.Kind, Label: req.Label, Host: req.Host, Port: req.Port, User: req.User,
		SSHKey: req.SSHKey, SSHPassword: req.SSHPassword, KeyPath: req.KeyPath, Note: req.Note,
		PreferCallback: req.PreferCallback, Enabled: req.Enabled,
	})
	if err != nil {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	}
	created, err := pg.CreateVPS(v)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	pg.RecordAudit(auditActor(r), "config", "vps_create", "success", clientIP(r),
		"登记 VPS "+vpsLabel(created), map[string]any{"vps_id": created.ID, "host": created.Host})
	writeJSON(w, http.StatusOK, map[string]any{"vps": vpsDTO(created)})
}

func (s *Server) updateVPS(w http.ResponseWriter, r *http.Request) {
	pg := s.pg(w)
	if pg == nil {
		return
	}
	id, ok := pathInt(r, "id")
	if !ok {
		writeErr(w, http.StatusBadRequest, "id 非法")
		return
	}
	cur, err := pg.GetVPS(id)
	if err != nil || cur == nil {
		writeErr(w, http.StatusNotFound, "VPS 不存在")
		return
	}
	var req struct {
		Kind           *string `json:"kind"`
		Label          *string `json:"label"`
		Host           *string `json:"host"`
		Port           *int    `json:"port"`
		User           *string `json:"user"`
		SSHKey         *string `json:"ssh_key"`      // 掩码/缺省 = 保留原私钥
		SSHPassword    *string `json:"ssh_password"` // 掩码/缺省 = 保留原口令
		KeyPath        *string `json:"key_path"`     // 显式空串 = 清掉路径
		Note           *string `json:"note"`
		PreferCallback *bool   `json:"prefer_callback"`
		Enabled        *bool   `json:"enabled"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	}
	merged := vpsReq{
		Kind: cur.Kind, Label: cur.Label, Host: cur.Host, Port: cur.Port, User: cur.User,
		KeyPath: cur.KeyPath, Note: cur.Note, PreferCallback: cur.PreferCallback, Enabled: &cur.Enabled,
	}
	if req.Kind != nil {
		merged.Kind = *req.Kind
	}
	if req.Label != nil {
		merged.Label = *req.Label
	}
	if req.Host != nil {
		merged.Host = *req.Host
	}
	if req.Port != nil {
		merged.Port = *req.Port
	}
	if req.User != nil {
		merged.User = *req.User
	}
	if req.KeyPath != nil {
		merged.KeyPath = *req.KeyPath
	}
	if req.Note != nil {
		merged.Note = *req.Note
	}
	if req.PreferCallback != nil {
		merged.PreferCallback = *req.PreferCallback
	}
	if req.Enabled != nil {
		merged.Enabled = req.Enabled
	}
	// 掩码/缺省 = 保留旧值（db 层用空串表示保留）。
	if req.SSHKey != nil && !vpsKeyIsMasked(*req.SSHKey) {
		merged.SSHKey = strings.TrimSpace(*req.SSHKey)
	}
	if req.SSHPassword != nil && !vpsKeyIsMasked(*req.SSHPassword) {
		merged.SSHPassword = *req.SSHPassword
	}
	v, err := buildVPSFromRequest(cur, merged)
	if err != nil {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	}
	upd, err := pg.UpdateVPS(v)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	pg.RecordAudit(auditActor(r), "config", "vps_update", "success", clientIP(r),
		"更新 VPS "+vpsLabel(upd), map[string]any{"vps_id": upd.ID})
	writeJSON(w, http.StatusOK, map[string]any{"vps": vpsDTO(upd)})
}

func (s *Server) deleteVPS(w http.ResponseWriter, r *http.Request) {
	pg := s.pg(w)
	if pg == nil {
		return
	}
	id, ok := pathInt(r, "id")
	if !ok {
		writeErr(w, http.StatusBadRequest, "id 非法")
		return
	}
	if err := pg.DeleteVPS(id); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	pg.RecordAudit(auditActor(r), "config", "vps_delete", "success", clientIP(r),
		fmt.Sprintf("删除 VPS #%d", id), map[string]any{"vps_id": id})
	writeJSON(w, http.StatusOK, map[string]any{"deleted": id})
}

// vpsCheck 探活：跑一条只读命令（echo + uname + id），把结果记进台账。
func (s *Server) checkVPS(w http.ResponseWriter, r *http.Request) {
	pg := s.pg(w)
	if pg == nil {
		return
	}
	id, ok := pathInt(r, "id")
	if !ok {
		writeErr(w, http.StatusBadRequest, "id 非法")
		return
	}
	v, err := pg.GetVPS(id)
	if err != nil || v == nil {
		writeErr(w, http.StatusNotFound, "VPS 不存在")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
	ok2, msg := false, ""
	if vpsKind(v) == vpsKindSocks5 {
		msg = "SOCKS5 出口探活未实现（当前只支持 SSH 跳板）"
	} else {
		out, code, err := s.vpsRun(ctx, v, "echo KAIYANG_VPS_OK && uname -a && id -un", 30*time.Second)
		if err != nil {
			msg = err.Error()
		} else if code == 0 && strings.Contains(out, "KAIYANG_VPS_OK") {
			ok2, msg = true, strings.TrimSpace(out)
		} else {
			msg = fmt.Sprintf("退出码 %d：%s", code, truncateForLog(out, 200))
		}
	}
	if e := pg.SetVPSCheck(id, ok2, msg); e != nil {
		log.Printf("[vps] 记录探活结果失败: %v", e)
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": ok2, "message": msg})
}

// buildVPSFromRequest 归一化 + 校验（cur 为 nil 表示新建）。
func buildVPSFromRequest(cur *db.VPSHost, req vpsReq) (*db.VPSHost, error) {
	v := &db.VPSHost{}
	if cur != nil {
		*v = *cur
	}
	v.Label = strings.TrimSpace(req.Label)
	v.Host = strings.TrimSpace(req.Host)
	v.User = strings.TrimSpace(req.User)
	v.KeyPath = strings.TrimSpace(req.KeyPath)
	v.Note = strings.TrimSpace(req.Note)
	v.PreferCallback = req.PreferCallback
	v.Enabled = true
	if req.Enabled != nil {
		v.Enabled = *req.Enabled
	}
	v.Kind = vpsKind(&db.VPSHost{Kind: req.Kind})
	v.Port = req.Port
	if v.Port == 0 {
		v.Port = 22
	}
	if v.Host == "" {
		return nil, errors.New("主机（IP 或域名）不能为空")
	}
	if v.Port < 1 || v.Port > 65535 {
		return nil, errors.New("端口必须在 1-65535")
	}
	if v.Kind == vpsKindSocks5 {
		return nil, errors.New("SOCKS5 出口代理当前版本不支持（只支持 SSH 跳板）")
	}
	if v.User == "" {
		v.User = "root"
	}
	if v.Label == "" {
		v.Label = v.Host
	}
	// 私钥/口令：显式给了新值就用新值；留空 = 保留（新建时为空也允许，先登记后补凭据）。
	if k := strings.TrimSpace(req.SSHKey); k != "" && !vpsKeyIsMasked(k) {
		v.SSHKey = k
	}
	if pw := req.SSHPassword; pw != "" && !vpsKeyIsMasked(pw) {
		v.SSHPassword = pw
	}
	return v, nil
}

// ---- 主机密钥 TOFU ----

// vpsHostKeyCallback 实现首次信任的主机密钥校验：
//   - 首次连接：把服务器公钥记进 <data>/vps_known_hosts，然后放行；
//   - 之后连接：必须与记录一致；不一致直接拒绝。
//
// 服务器重装/换机后指纹会变：确认无误后删掉 vps_known_hosts 里对应行重连即可。
func (s *Server) vpsHostKeyCallback() ssh.HostKeyCallback {
	path := filepath.Join(s.m.dir, "vps_known_hosts")
	return func(hostname string, remote net.Addr, key ssh.PublicKey) error {
		// x/crypto/ssh 传入的 hostname 通常带端口，但自定义 Dial 路径可能只有主机名；
		// knownhosts 的校验函数要求 host:port，缺端口会直接报错。这里补齐默认 22。
		host := hostname
		if _, _, err := net.SplitHostPort(host); err != nil {
			host = net.JoinHostPort(host, "22")
		}
		cb, err := knownhosts.New(path)
		if err == nil {
			switch e := cb(host, remote, key); {
			case e == nil:
				return nil
			case isUnknownHostKey(e):
				return appendKnownHost(path, host, key)
			case isHostKeyMismatch(e):
				return fmt.Errorf("VPS %s 的主机密钥与记录不一致：可能换机或遭中间人冒充。确认无误后删除 %s 中对应行再重试", host, path)
			default:
				return e
			}
		}
		if !os.IsNotExist(err) {
			return err
		}
		return appendKnownHost(path, host, key)
	}
}

func isUnknownHostKey(err error) bool {
	var ke *knownhosts.KeyError
	return errors.As(err, &ke) && len(ke.Want) == 0
}

func isHostKeyMismatch(err error) bool {
	var ke *knownhosts.KeyError
	return errors.As(err, &ke) && len(ke.Want) > 0
}

// appendKnownHost 追加一行 known_hosts（0600，不存在则创建）。
func appendKnownHost(path, hostname string, key ssh.PublicKey) error {
	f, err := os.OpenFile(path, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o600)
	if err != nil {
		return fmt.Errorf("记录 VPS 主机密钥失败: %w", err)
	}
	defer f.Close()
	_ = os.Chmod(path, 0o600)
	_, err = f.WriteString(knownhosts.Line([]string{knownhosts.Normalize(hostname)}, key) + "\n")
	return err
}

// vpsToolsForTest 暴露工具构造，供测试断言 schema（不在生产路径调用）。
var _ = func() []actool.CoreTool { return nil }
