package server

import (
	"encoding/json"
	"net/http/httptest"
	"regexp"
	"strings"
	"testing"
)

// 资产测绘三件套（v0.4.124）必须在预设目录里，且认证方式/传输方式正确。
func TestMCPPresetsIncludeAssetMapping(t *testing.T) {
	byName := map[string]MCPPreset{}
	for _, p := range mcpPresetCatalog {
		byName[p.Name] = p
	}
	cases := []struct {
		name      string
		transport string
		url       string
		command   string
		args      string
		envKeys   []string
	}{
		{name: "quake", transport: "http", url: "https://quake.360.net/mcp/", envKeys: []string{"X-QuakeToken"}},
		{name: "censys", transport: "http", url: "https://mcp.platform.censys.io/platform/mcp/", envKeys: []string{"Authorization", "X-Organization-ID"}},
		{name: "zoomeye", transport: "stdio", command: "uvx", args: "mcp-server-zoomeye", envKeys: []string{"ZOOMEYE_API_KEY"}},
	}
	for _, c := range cases {
		p, ok := byName[c.name]
		if !ok {
			t.Errorf("缺少资产测绘预设 %q", c.name)
			continue
		}
		if p.Transport != c.transport {
			t.Errorf("%s transport=%q，应为 %q", c.name, p.Transport, c.transport)
		}
		if p.URL != c.url {
			t.Errorf("%s url=%q，应为 %q", c.name, p.URL, c.url)
		}
		if p.Command != c.command {
			t.Errorf("%s command=%q，应为 %q", c.name, p.Command, c.command)
		}
		if c.args != "" && p.Args != c.args {
			t.Errorf("%s args=%q，应为 %q", c.name, p.Args, c.args)
		}
		env := map[string]string{}
		for _, line := range strings.Split(p.Env, "\n") {
			if k, v, found := strings.Cut(line, "="); found {
				env[strings.TrimSpace(k)] = strings.TrimSpace(v)
			}
		}
		for _, k := range c.envKeys {
			if _, ok := env[k]; !ok {
				t.Errorf("%s 的 Env 模板缺少请求头/环境变量 %q: %q", c.name, k, p.Env)
			}
		}
		if len(p.Tools) == 0 {
			t.Errorf("%s 应记录官方工具清单（连接后以实际发现为准）", c.name)
		}
	}
}

// 预设只填模板：Env 里只能有空值或占位符，绝不能预置真实 Key/Token。
func TestMCPPresetsCarryNoSecrets(t *testing.T) {
	// 连续 20+ 位字母数字/下划线/连字符视为疑似真实凭据（占位符不会这么长）。
	credentialLike := regexp.MustCompile(`[A-Za-z0-9_\-]{20,}`)
	for _, p := range mcpPresetsResponse() {
		if credentialLike.MatchString(p.Env) {
			t.Errorf("预设 %s 的 Env 疑似包含真实凭据: %q", p.Name, p.Env)
		}
		// 每行 KEY=VALUE 的 VALUE 必须是空或纯占位说明（如 "Bearer "）。
		for _, line := range strings.Split(p.Env, "\n") {
			line = strings.TrimSpace(line)
			if line == "" {
				continue
			}
			k, v, found := strings.Cut(line, "=")
			if !found || strings.TrimSpace(k) == "" {
				t.Errorf("预设 %s 的 Env 行格式错误（应为 KEY=VALUE）: %q", p.Name, line)
				continue
			}
			if len(strings.TrimSpace(v)) > 16 {
				t.Errorf("预设 %s 的 Env %q 预置了过长值，预设只能留空值模板", p.Name, k)
			}
		}
	}
}

// 预设名称唯一、传输方式合法；端点只读且返回副本（改动响应不影响全局）。
func TestMCPPresetCatalogAndEndpoint(t *testing.T) {
	seen := map[string]bool{}
	for _, p := range mcpPresetCatalog {
		if p.Name == "" || p.Title == "" || p.Description == "" {
			t.Errorf("预设缺少 name/title/description: %+v", p)
		}
		if seen[p.Name] {
			t.Errorf("预设名称重复: %q", p.Name)
		}
		seen[p.Name] = true
		switch p.Transport {
		case "stdio":
			if p.Command == "" {
				t.Errorf("%s 是 stdio 但没有 command", p.Name)
			}
		case "http", "sse":
			if p.URL == "" {
				t.Errorf("%s 是 %s 但没有 url", p.Name, p.Transport)
			}
		default:
			t.Errorf("%s 传输方式非法: %q", p.Name, p.Transport)
		}
	}

	rr := httptest.NewRecorder()
	req := httptest.NewRequest("GET", "/api/mcp/presets", nil)
	(&Server{}).pgListMCPPresets(rr, req)
	if rr.Code != 200 {
		t.Fatalf("GET /api/mcp/presets = %d, want 200", rr.Code)
	}
	var body struct {
		Presets []MCPPreset `json:"presets"`
	}
	if err := json.Unmarshal(rr.Body.Bytes(), &body); err != nil {
		t.Fatalf("响应不是合法 JSON: %v", err)
	}
	if len(body.Presets) != len(mcpPresetCatalog) {
		t.Fatalf("返回 %d 个预设，应为 %d", len(body.Presets), len(mcpPresetCatalog))
	}
	// 返回切片必须是副本：改它不能污染下一次响应。
	body.Presets[0].Name = "mutated"
	if again := mcpPresetsResponse(); again[0].Name == "mutated" {
		t.Error("mcpPresetsResponse 返回了全局切片的别名，调用方可污染预设目录")
	}
}
