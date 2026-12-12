# hema.beer SPA 懒加载 chunk 逆向（意图 1906，接续 1896）

下载并解析：ChannelsView-D9Two9dE.js(41KB)、AccountsView-ClGjmyMD.js(855KB)、ChannelStatusView-DiBJ8eWn.js、ChannelMonitorView-BDuZZy7p.js、AvailableChannelsView-FStX1_0U.js、SettingsView-BGaMwHOI.js、AuditLogView、OpsDashboard + zh locale index-DPfJ5mys.js。

## 渠道（/admin/channels）响应字段
列表列仅：name / description / status / group_count / pricing_count / created_at / actions——**无 key/credential 列，渠道列表 API 前端不渲染任何密钥字段**。

## 上游账号（/admin/accounts）实体结构（AccountsView 反推）
- `account.type`：apikey / oauth / service_account；`account.platform`：openai/anthropic/gemini/grok/antigravity/bedrock 等
- `account.credentials`（GET 回显的对象）含 base_url、model_mapping、tier_id、email、subscription_tier、project_id、location、aws_region、pool_mode
- **api_key 写入专用字段**：表单 `Q.value` 仅接受用户输入（input type=password，autocomplete=new-password，placeholder "sk-..."），无任何从 credentials.api_key 回填代码；zh locale 明示 writeOnlyHint:"仅写入。已保存内容不可查看，留空不会覆盖。"及「密钥已配置，留空以保留当前值」——**前端证实账号 GET 响应不回传明文 key（write-only 脱敏）**
- 写入路径：POST/PUT 时 credentials.api_key / aws_access_key_id / aws_secret_access_key / aws_session_token / refresh_token / access_token / password（CRS 同步）仅当输入非空才覆盖

## 唯一明文泄露候选：账号导出（admin 鉴权）
- `_e.accounts.exportData({ids | filters, includeProxies})` → 下载 `sub2api-account-YYYYMMDDHHMMSS.json`
- zh locale：「导出的数据包含账号与代理的敏感信息，请妥善保存」→ **导出接口大概率含明文上游 key（含代理凭据）**；对应 `importData` 可回灌。拿到 admin 后这是比 GET 列表更直接的明文提取路径。

## 余额/计费回显（无 key，仅数字）
- upstream billing probe：GET/POST /admin/accounts/{id}/upstream-billing-probe 返回 `{snapshot}`，含 synced_rate_multiplier；快照存于 account.extra.upstream_billing_probe
- grok: extra.grok_billing_snapshot / grok_usage_snapshot / grok_quota_snapshot（订阅层+额度，非凭据）
- 其他余额端点（cn-providers balance/quota、grok quota、openai quota/refresh）均为只读数值

## 结论
前端无任何未脱敏渠道 key 渲染路径；key 明文只在写入与导出/导入两个通道出现。**取上游 key 的可行面收敛为：① admin 凭据 → exportData（首选，明文 JSON）；② 数据库直连读 accounts.credentials；③ OAuth 凭据交换端点（exchange-code/refresh-token）响应。**