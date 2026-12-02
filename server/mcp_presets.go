package server

// MCP 预设目录（表单模板，不落库）。
//
// 预设只服务于「添加 MCP」表单的自动填充：GET /api/mcp/presets 返回模板，
// 前端点选后把字段填进表单，用户确认后才走 POST /api/mcp 写库。因此这里
// 绝不持有任何真实凭据——Env 里只有空值/占位符模板，用户自己补 Key。
//
// 资产测绘三件套（v0.4.124 同步）：
//   - Quake / Censys 是官方托管 Streamable HTTP，Env 即认证请求头；
//   - ZoomEye 是官方 PyPI 包 mcp-server-zoomeye，uvx 拉起，Env 是 API Key。
//
// 新增预设时保持「只用官方/主流实现」的原则，不收录非官方包装。

// MCPPreset 是一个 MCP 服务器表单模板。它没有 ID/Enabled 字段：预设本身
// 不是一条服务器记录，也不代表任何启用状态。
type MCPPreset struct {
	Name        string   `json:"name"`
	Title       string   `json:"title"`
	Description string   `json:"description"`
	Transport   string   `json:"transport"` // stdio | http | sse
	Command     string   `json:"command,omitempty"`
	Args        string   `json:"args,omitempty"`
	URL         string   `json:"url,omitempty"`
	Requires    string   `json:"requires,omitempty"` // 运行前提提示
	Env         string   `json:"env,omitempty"`      // KEY=VALUE 每行一条；只放占位符
	Tools       []string `json:"tools,omitempty"`    // 官方 server 工具清单（连接后以实际发现为准）
}

// mcpPresetCatalog 是内置预设的单一事实源。返回给前端时复制切片，避免
// 调用方改写全局状态。
var mcpPresetCatalog = []MCPPreset{
	{
		Name:        "playwright",
		Title:       "Playwright 浏览器",
		Description: "浏览器自动化：真实渲染页面、截图、读取 DOM、填表单。",
		Transport:   "stdio",
		Command:     "npx",
		Args:        "@playwright/mcp@latest --headless --no-sandbox",
		Requires:    "镜像已内置；裸机需 node ≥ 20",
	},
	{
		Name:        "chrome-devtools",
		Title:       "Chrome DevTools",
		Description: "Chrome 原生调试协议：性能追踪、网络请求、控制台与 DOM 检查。",
		Transport:   "stdio",
		Command:     "npx",
		Args:        "chrome-devtools-mcp@latest --headless",
		Requires:    "需本机 Chrome/Chromium",
	},
	{
		Name:        "burp",
		Title:       "Burp Suite MCP",
		Description: "接 Burp 的代理历史与扫描能力（官方 MCP 扩展）。",
		Transport:   "sse",
		URL:         "http://127.0.0.1:9876/sse",
		Requires:    "需 Burp 安装 MCP 扩展并开启 9876 端口",
	},
	{
		Name:        "fetch",
		Title:       "Fetch 网页抓取",
		Description: "抓取网页并把正文转成 Markdown 供分析（外部资料、文档）。",
		Transport:   "stdio",
		Command:     "uvx",
		Args:        "mcp-server-fetch",
		Requires:    "需 uv（pip install uv）",
	},
	{
		Name:        "sequential-thinking",
		Title:       "Sequential Thinking",
		Description: "分步推理草稿板：把复杂问题拆成可回退的思考链。",
		Transport:   "stdio",
		Command:     "npx",
		Args:        "@modelcontextprotocol/server-sequential-thinking",
		Requires:    "需 node ≥ 18",
	},
	{
		Name:        "memory",
		Title:       "Memory 知识库",
		Description: "跨会话持久化的实体/关系记忆（本地 JSON）。",
		Transport:   "stdio",
		Command:     "npx",
		Args:        "@modelcontextprotocol/server-memory",
		Requires:    "需 node ≥ 18",
	},
	{
		Name:        "filesystem",
		Title:       "Filesystem 文件访问",
		Description: "读写指定目录下的文件（默认限定任务数据目录）。",
		Transport:   "stdio",
		Command:     "npx",
		Args:        "@modelcontextprotocol/server-filesystem /opt/kaiyang/data",
		Requires:    "需 node ≥ 18；路径按需修改",
	},
	{
		Name:        "hexstrike",
		Title:       "HexStrike 工具桥",
		Description: "桥接 150+ 安全工具（nmap/sqlmap/metasploit/nuclei/ghidra…），AI 统一调度。",
		Transport:   "stdio",
		Command:     "python3",
		Args:        "mcp-servers/hexstrike-ai/hexstrike_mcp.py --server http://127.0.0.1:5000",
		Requires:    "先把 hexstrike-ai 克隆到 mcp-servers/ 并启动 hexstrike_server.py（:5000）",
	},
	{
		Name:        "fofa",
		Title:       "FOFA 资产测绘",
		Description: "按域名/证书/端口/指纹搜资产（内置 one-fox 通道与多账号轮换）。",
		Transport:   "stdio",
		Command:     "uv",
		Args:        "--directory mcp-servers/fofa run python fofa.py",
		Requires:    "需 uv（--with-tools 已装）；环境变量填 FOFA_EMAIL/FOFA_KEY",
	},
	{
		Name:        "quake",
		Title:       "Quake 资产测绘",
		Description: "360 Quake 官方 MCP：按 DSL 搜 IP/端口/域名/服务资产，聚合统计、企业与单位资产查询、扫描任务历史。",
		Transport:   "http",
		URL:         "https://quake.360.net/mcp/",
		Requires:    "请求头填 X-QuakeToken=<个人中心 API Token>；按平台积分计费",
		Env:         "X-QuakeToken=",
		Tools: []string{
			"quake_service_data", "quake_service_aggregation",
			"compound_expand", "compound_expand_status", "compound_expand_result",
			"scan_task_history", "runtime_scan_result", "scan_target",
			"quake_company_asset_search", "quake_company_asset_aggregation",
			"quake_company_unit_search", "quake_company_unit_aggregation",
			"quake_company_business_info_search",
		},
	},
	{
		Name:        "censys",
		Title:       "Censys 资产测绘",
		Description: "Censys 官方托管 MCP：自然语言转 CenQL 搜互联网资产、主机暴露面分析、CVE 影响排查与查询语法辅助。",
		Transport:   "http",
		URL:         "https://mcp.platform.censys.io/platform/mcp/",
		Requires:    "请求头填 Authorization=Bearer <个人访问令牌> 与 X-Organization-ID=<组织ID>；该 server 列工具也要认证，填好后点「刷新」",
		Env:         "Authorization=Bearer \nX-Organization-ID=",
		Tools: []string{
			"investigate_host", "discover_attack_surface",
			"retrieve_cve_details", "investigate_cve",
			"validate_censys_query", "generate_query", "generate_and_search_query",
			"search_field_help", "get_query_examples",
			"list_available_data_definition_groups",
			"list_available_data_definitions", "get_data_definition",
		},
	},
	{
		Name:        "zoomeye",
		Title:       "ZoomEye 资产测绘",
		Description: "知道创宇 ZoomEye 官方 MCP：按 dork 搜主机/Web 资产（IPv4/IPv6/网站），附漏洞库按编号或关键词查询。",
		Transport:   "stdio",
		Command:     "uvx",
		Args:        "mcp-server-zoomeye",
		Requires:    "需 uv（--with-tools 已装，首次 uvx 自动拉包）；环境变量填 ZOOMEYE_API_KEY",
		Env:         "ZOOMEYE_API_KEY=",
		Tools:       []string{"zoomeye_search", "zoomeye_vuldb_by_id", "zoomeye_vuldb_by_keyword"},
	},
	{
		Name:        "context7",
		Title:       "Context7 文档检索",
		Description: "按库名检索最新官方文档与用法（写 PoC 时查 API）。",
		Transport:   "stdio",
		Command:     "npx",
		Args:        "@upstash/context7-mcp",
		Requires:    "需 node ≥ 18；高频使用可在环境变量填 API_KEY",
	},
}

// mcpPresetsResponse 返回预设列表。只读模板，不查库、不写库。
func mcpPresetsResponse() []MCPPreset {
	out := make([]MCPPreset, len(mcpPresetCatalog))
	copy(out, mcpPresetCatalog)
	return out
}
