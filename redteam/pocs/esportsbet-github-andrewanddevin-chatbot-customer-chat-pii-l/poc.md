# esportsbet.io 真实客服对话与会员 PII 公开泄露（GitHub 公共仓库 andrewanddevin/chatbot）

- 来源：task#27（一键创建·全流程，目标 esportsbet.io），finding_id=195/196
- 验证状态：finding_checks.verdict=verified / findings.status=confirmed（2026-11-05 实测）
- 严重度：high（vuln_class: sensitive-data-exposure）

## 概述

公共 GitHub 仓库 `github.com/andrewanddevin/chatbot`（public，branch main，2026-07-09 创建，
owner 用户名 andrewanddevin / 绑定邮箱 <REDACTED>）公开了 **6483 条 EsportsBet.io 真实客服对话**
（data/chat_history_curated.jsonl），另含 knowledge_base.jsonl（46 条）、system_prompt.md、
src/ 服务端 RAG 代码，全量约 5.6M，已实际 clone 到手。

匿名化只覆盖了邮箱与部分 ID：原始 email 正则 0 命中、`[EMAIL]` 占位 426 次、`[ID]` 占位 1929 次；
**但同一文件中：**
- **106 个互不相同的真实会员用户名**未脱敏（`username is/username:` 宽松正则统计；严格
  `Your username is` 句式 ≥20 个命中——同文件其他位置明明用了 `[ID]` 占位，脱敏不一致实锤；
  具体名单勿在报告罗列，跑下方命令即得）；
- **64 个互不相同的 64-hex 链上交易哈希**（22 个 tronscan.org 交易链接、2 个 stellar.expert）、
  **909 处金额字样**（宽松正则；严格「数字 USD/USDT 后缀」正则 152 处——两口径都对，
  取决于正则宽度）、**43 处 KYC 手持纸条规程描述**（可作社工素材），
  可把会员账号与真实充值/提现资金流水一一关联；
- 1 条客户粘贴的完整游戏入口 URL 携带会话 token（hex 串 + "x02" 网关后缀格式，域名
  esbseamlessx02.kzonlinegame.com，参数 parent=esportsbet.io）——**该 token 已于 2026-11-05
  经域内同构网关实测失效，会话劫持不成立**（判据另见负面条目
  esportsbet-seamless-token-hijack-getsp-refuted）。

## 前置条件

- 数据集部分：仅需公网访问 GitHub，无需任何账号或凭据，零目标站请求；
- token 有效性验证部分（可选）：需非受限地区出口（HK/FR 出口被 esb/esbdjt.esportsbet.io
  geo-block；sb.esportsbet.io 同出口可通）。

## 复现步骤

```bash
# ① 仓库公开且完整包含客服对话数据集（判据：6483 行）
git clone https://github.com/andrewanddevin/chatbot.git && cd chatbot
wc -l data/chat_history_curated.jsonl     # → 6483
git log --oneline
# → 18 commits；最新 2ee08fb 2026-07-09T07:43:43Z 'Add files via upload'（全部 data/*.jsonl 已入库）

# ② 匿名化覆盖面审计：邮箱已匿名化但 64 个真实链上交易哈希保留
python3 -c "import json,re; t=''.join((r.get('customer_question','') or '')+(r.get('resolution_exchange','') or '') for r in map(json.loads,open('data/chat_history_curated.jsonl'))); print(len(re.findall(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}',t)), t.count('[EMAIL]'), len(set(re.findall(r'\b[0-9a-fA-F]{64}\b',t))))"
# → email_raw=0  [EMAIL]=426  distinct_64hex=64

# ③ 真实会员用户名未脱敏（同文件其他处使用 [ID] 占位，脱敏不一致）
grep -o 'Your username is [A-Za-z0-9_.-]*' data/chat_history_curated.jsonl | head
# → 26 条命中；全文件宽松正则（username is/username:）去重 106 个真实用户名

# ④ 链上资金流水关联：交易哈希 + 金额 + 链上浏览器链接
grep -c 'tronscan.org/#/transaction' data/chat_history_curated.jsonl   # → 22
grep -c 'stellar.expert' data/chat_history_curated.jsonl               # → 2
grep -oE '\b[0-9a-fA-F]{64}\b' data/chat_history_curated.jsonl | sort -u | wc -l   # → 64
grep -oE '([0-9]+(\.[0-9]+)?)\s*(USD|USDT)' data/chat_history_curated.jsonl | wc -l  # → 152（严格口径）
grep -c 'KYC' data/chat_history_curated.jsonl                          # KYC 手持纸条规程 ≈43 处

# ⑤ 泄露一条含会员会话 token 的完整游戏入口 URL
grep -o 'https://esbseamlessx02.kzonlinegame.com[^"]*' data/chat_history_curated.jsonl
# → ...&id=3740&token=<REDACTED:hex+x02>&languageCode=0&...&parent=esportsbet.io

# ⑥ token 有效性验证走域内同构网关 sb.esportsbet.io（宿主 kzonlinegame.com 授权范围外勿碰）
#    基线（匿名态）：空 Token → StatusCode 100
curl -sk -X POST 'https://sb.esportsbet.io/api/HomeV6/GetSP' \
  -H 'Content-Type: application/json' -d '{"Token":"","BrandId":1}'
# → 200 {"mi":4500,"mn":"X02SBSW",...,"StatusCode":100}

# ⑦ 带泄露 token 复测 → StatusCode 102 + mu/lg 空 = 已失效，劫持不成立
curl -sk -X POST 'https://sb.esportsbet.io/api/HomeV6/GetSP' \
  -H 'Content-Type: application/json' -d '{"Token":"<REDACTED:泄露token>","BrandId":1}'
# → 200 同档案但 StatusCode:102，mu/lg（会员名/登录态）为空
```

## 判据（命中即成立）

1. 匿名克隆 `git clone` 成功、`data/chat_history_curated.jsonl` 解析出 6483 行 JSON（每行一条对话）；
2. 邮箱正则 0 命中 + `[EMAIL]`/`[ID]` 占位大量出现 → 说明做过匿名化处理；
3. 同一文件内残留真实会员用户名（去重 106 个）→ 匿名化不一致（选择性漏脱敏）；
4. 64-hex 交易哈希去重 64 个（22 tronscan + 2 stellar.expert 链接）+ 金额多处 → 会员账号可关联真实资金流水；
5. 游戏入口 URL 带 token + `parent=esportsbet.io` → 指向目标站会话体系；
6. GetSP 对照：空 Token=StatusCode 100（匿名基线），泄露 token=StatusCode 102 且 mu/lg 空 → token 失效。

满足 1+3（或 1+4）即可判定「数据泄露」成立；6 是 token 劫持路线的定性判据（102=死 token，别再投入）。

## 负面/已证否（省得重走）

- **token 已失效**：GetSP StatusCode 102 + mu/lg 空 → 会话劫持不成立（详见负面条目）；
- **.env.example 仅占位符**（模板变量），无真实秘密；
- **git 历史 18 个 commit 无未脱敏数据版本**（历史版本同样是匿名化后数据）；
- **仓库无硬编码 API key/密码**；
- **主站无自托管 bot 实例**（客服走第三方 Tawk livechat），不存在「接管其 bot」路线；
- **token 原生宿主 esbseamlessx02.kzonlinegame.com 在授权范围外，全程零请求**。

## 边界与注意事项

- **载体为域外公共代码托管平台**，非 esportsbet.io 主机漏洞；报告归类为 OSINT/第三方数据泄露面
  （本例关联「用户数据」类目标），未拿到服务器权限，属数据泄露类成果。
- 复用打击面：任何「客服对话导出/训练数据集被上传到公共仓库」的博彩、交易所、SaaS 目标都适用
  同一套审计正则（步骤 ②③④ 原样照跑，换文件路径即可）。
- 仓库可能随时删除/转私有；发现后应立即快照（本例元数据已落盘 data/tasks/27/i5580/repo_meta_andrewanddevin_chatbot.json）。
- 数据主体 PII（会员用户名、交易哈希、金额、token）不要在报告正文原样罗列，给复现命令与统计数字即可。

## 失败时常见原因

- `git clone` 返回 404：仓库已删或转私有 → 查 Wayback Machine / GitHub API 缓存快照 / Google cache；
- 统计数字对不上：jsonl 每行一个 JSON 对象，字段名以 `customer_question` / `resolution_exchange` 为准
  （其他字段如 hist_04676 为对话 ID 前缀）；金额口径差异来自正则宽度（严格后缀 152 / 宽松 909）；
- 出口代理被 GitHub 风控（clone 卡住/403）→ 换出口 IP 或直连重试；
- GetSP 打不通/报 ERR：esb/esbdjt 子域 geo-block（HK 出口 ERR 01-01-000、FR 出口 ERR 08-01-000），
  token 验证一律走 sb 子域。

## 证据（task#27，2026-11-05，本机 macOS + git 2.50，工作目录 data/tasks/27/i5580）

git clone https://github.com/andrewanddevin/chatbot.git → data/chat_history_curated.jsonl 6483 条；
正则统计：email_raw=0、[EMAIL]=426、[ID]=1929、互不相同 64-hex 交易哈希 64 个（22 tronscan + 2 stellar.expert）、
金额 909 处（宽松）/152 处（严格）、KYC 规程 43 处、去重真实会员用户名 106 个；
hist_04676 含游戏入口 URL（token=<REDACTED>）与 parent=esportsbet.io；
提交 2ee08fb（2026-07-09T07:43:43Z）为最终上传；仓库元数据取自 GitHub API 已落盘。
token 劫持实测（出口 51.210.179.47，流量采集 1793830403-8197/8199）：空 Token 基线 StatusCode:100，
泄露 token → StatusCode:102 且 mu/lg 空 → 已失效。已落库 fact 5619。