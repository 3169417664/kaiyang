# MaxAPI v33.1.10（ShellAPI fork）GET /api/pricing 零凭据读取定价体系与未公开模型清单

来源：task#218 / finding_id=3390（verdict=verified / status=confirmed），2026-11-12 21:51–21:56 UTC
同实例其他面：kb#28204（/api/expenses/finance/* 功能门先于鉴权）、kb#7（New API / one-api 未授权面审计清单）

## 一句话

`GET /api/pricing` 不挂任何鉴权：零 Cookie / 零 Authorization 返回 `200` + 38507B，泄露内部 group 名与倍率、`pricing_version`、4 条 `billing_expr` 分层计费公式、38 个公开模型的 ratio 体系，以及 `ModelConditionalPricing` 94 键中 85 条未在公开价格表出现的未公开模型的分层 In/Out 倍率。

## 前置条件

- 目标为 MaxAPI v33.1.10 / ShellAPI fork，HTTP 明文 `:3000` 可达
- 零账号、零 Cookie、零 Authorization，只读 GET
- **必须 `curl -sS --noproxy '*'` 直连**：本地/平台 mitm 代理会改写响应或 TLS 中断，是本类目标第一假阴性来源
- 串行间隔 ≥3s，单发不重试（只读配置面，不需要压测）

## 步骤 1 — 404 基线（先拿模板，后面靠正文判别）

```bash
B=http://<origin_ip>:3000
curl -sS --noproxy '*' -m 25 -A "$ARTEX_UA" -H 'Accept: */*' \
  "$B/api/zzq_nonexist_122555" -w '\n[%{http_code} %{size_download}B]\n'
```

期望：`404 / 141B`

```json
{"error":{"message":"Invalid URL (GET /api/zzq_nonexist_122555)","localized_message":"","type":"invalid_request_error","param":"","code":""}}
```

该 fork 的 404 是 OpenAI 兼容包装模板：**判别「路由未注册」看 `Invalid URL (GET <path>)` 正文模板，不要只比字节数**（路径长度不同会改变字节数）。

## 步骤 2 — 主判据：零凭据读全量定价

```bash
curl -sS --noproxy '*' -m 25 -A "$ARTEX_UA" -H 'Accept: application/json' \
  "$B/api/pricing" -D hdr.txt -o pricing.json -w '[%{http_code} %{size_download}B]\n'
```

实测命中：

```
HTTP 200 / 38507B / md5 926c1f3a5f17ae96aae519314df44043
Content-Type: application/json; charset=utf-8
X-Shellapi-Request-Id: 2026111221513690170085896e93ae3X7PAt30w
```

body 关键结构：

```json
{"success":true,"message":"","data":[ ...38 条模型定价... ],
 "vendors":[{"id":1,"name":"Midjourney"},{"id":2,"name":"OpenAI"}],
 "group_ratio":{"default":1,"svip":1,"vip":1},
 "usable_group":{"default":"default","svip":"svip","vip":"vip"},
 "auto_groups":[],
 "supported_endpoint":{"image-generation":{"label":"Image Generations","path":"/v1/images/generations","method":"POST"},
                       "openai":{"label":"OpenAI Chat Completions","path":"/v1/chat/completions","method":"POST"}},
 "pricing_version":"shell-api-modelmak-v1",
 "ModelConditionalPricing":{ ...94 键... }}
```

判读要点：

- `200` + `success:true` + `data[]` 非空 = 匿名可读定价
- `group_ratio` / `usable_group` 暴露内部套餐分组名（default/vip/svip），可直接作为后续越权/计费测试的 group 字典
- `pricing_version` 可识别 fork 构建（本例 `shell-api-modelmak-v1`）
- `data[]` 每条含 `model_name`、`quota_type`、`model_ratio`、`model_price`、`owner_by`、`completion_ratio`、`enable_groups`、`supported_endpoint_types`、`pricing_version`

## 步骤 3 — 未公开模型清单（本条核心增量）

`ModelConditionalPricing` 共 **94 键**，其中 **85 键不在公开 `data[]` 内**。抽样（键名 → 分层条件 in/out 倍率）：

```
claude-haiku-5-5 / anthropic/claude-haiku-5-5* / claude-haiku-5-5*   [0-100000] in=0.05 out=5 ; [100001--1] in=0.25 out=5
gemini-2.5-pro / -search / -computer-use-preview*                    [0-200000] in=0.625 out=8 ; [200001-] in=1.25 out=6
gemini-3.1-pro-preview / -search / -search-*                         [0-200000] in=1 out=6 ; [200001-] in=2 out=4.5
gpt-5.5 / gpt-5.5-pro / gpt-5.5-pro-*                                [0-271999] in=2.5~15 out=6 ; [272000-] in=5~30 out=4.5
gpt-5.6-cyber / gpt-daybreak-red-latest / gpt-daybreak-blue-latest   [0-272000] in=2~6.25 out=5~6
qwen-flash / qwen-plus / qwen3-coder-{flash,plus} / qwen3-max / qwen3-vl-plus /
qwen3.5-{flash,plus} / qwen3.6-{flash,max-preview,plus} / qwen3.7-plus 全族（含日期版本与 * 通配）
                                                                     2~4 档 128K/256K/320K/1M 阶梯倍率
```

即：公开价格表只挂 38 个 OpenAI + Midjourney 模型，而实际计价引擎里还配置了 Anthropic / Gemini / 通义千问多族共 85 条未公开模型的完整倍率。

## 步骤 4 — billing_expr 分层计费公式（原文）

```
gpt-6-astra: len <= 272000 ? tier("standard", p * 10 + c * 50 + cr * 1 + cc * 12.5 + cc12h * 25) : tier("long_context", p * 20 + c * 75 + cr * 2 + cc * 25 + cc12h * 50)
gpt-image-2: tier("standard", p * 5 + cr * 1.25 + img * 8 + img_cr * 2 + c * 30)
gpt-image-2.5-flare / gpt-image-2.5-sunburst: tier("standard", p * 5 + cr * 1.25 + img * 8 + img_cr * 2 + c * 30)
```

`billing_expr` 直接暴露计价变量命名与分层阈值（272000 token 分界、长上下文倍率翻倍口径）。

## 步骤 5 — 复现稳定性

间隔 ≥3s 重发同一请求：`200 / 38507B / md5 926c1f3a5f17ae96aae519314df44043`，与上一发**逐字节相同**（`data[]` 38 条、`ModelConditionalPricing` 94 键、`group_ratio` 一致）⇒ 非一次性缓存或抖动。

## 步骤 6 — 阴性对照（排除「全站无鉴权」的误判）

同批次同 host：

```
GET /api/user/groups    → 401 / 158B / md5 2ee2e054ba98b96b414c948f4a71b583 {"code":"AUTH_REQUIRED",...}
GET /api/models         → 401 / 158B 同 md5
GET /api/ratio_config   → 403 / 73B  {"message":"The ratio configuration API is not enabled.","success":false}
GET /api/models_enabled → 404 / 136B {"error":{"message":"Invalid URL (GET /api/models_enabled)",...}}
```

⇒ 同一 `/api` 前缀下 **401/403/404/200 四态并存**，pricing 的 200 是控制器级未挂鉴权/有意公开，而非全局拦截层失效造成的假象。这一对照必须做，否则结论会被误读成「全站裸奔」。

## 步骤 7 — 边界（不夸大）

对 pricing 响应全文做敏感键名扫描：

```
base_url=0 channel=0 channel_id=0 upstream=0 api_base=0 key=0
secret=0 token=0 endpoint_url=0 proxy=0 host=0 url=0
全文 grep 'https\?://' → 零命中
```

⇒ 未泄露上游渠道地址或任何密钥/令牌值。本条为「定价体系与未公开模型清单的配置面过度暴露」，**不是凭据泄露、不构成权限获取**，定 medium。

## 失败时的常见原因（按概率）

1. 走了代理 → `000` / `502` / 响应被改写。必须 `--noproxy '*'`。
2. 只按字节数判命中 → gzip/版本差异会飘；判据应是 `200 + success:true + data[] + ModelConditionalPricing`。
3. 把 `/api/pricing` 的 200 当成「全站无鉴权」→ 必须补步骤 6 的 401 对照。
4. 目标不是该 fork → 该端点可能 404 或返回不同结构；先用 `/api/status` 取 `version` 归因。
5. 连发过快触发限速 → 串行 ≥3s，出现 429 立即停手。

## 证伪条件

- 零凭据 GET `/api/pricing` 返回 401/403；或
- 返回体不含 `group_ratio` / `usable_group` / `pricing_version` / `ModelConditionalPricing`；或
- `ModelConditionalPricing` 的键全部落在 `data[]` 已公开模型内。

实测两发均 200/38507B 且四类字段齐全、94 键中 85 键为未公开模型，未出现任一证伪情形。

## 证据锚点

- 2026-11-12 21:51–21:56 UTC，ARTEX 执行机（Windows 侧 cmd/bash + curl 8.x），`curl -sS --noproxy '*'` 直连 `http://209.236.112.246:3000`，零 Cookie / 零 Authorization、零写、只读 GET，串行 3.2s 共 16 发。
- 原始响应落盘 `/root/artex/data/tasks/218/i122555/`：`s04__api_pricing.body`、`s16_pricing_rep.body`、`r00_404.body` 等。
- 平台同端点历史报文 `traffic 1794470022-0444`（200 / 38507B，`X-Shellapi-Request-Id: 2026111207534191198192996e93ae3jzgWAI3f`）可逐字节对照。