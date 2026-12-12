# 访问码门只保护 UI 与部分 API：GET /api/market-interpretation/latest 完全匿名可读

## 适用面
「访问码 / 邀请码」型前端门（UI 弹码 + `/api/auth/status` 返回 authorized:false）常被误认为整站受控。实际鉴权只加在部分 handler 上：数据读取端点是裸的。换个同类站先抽三发——一个 auth 状态接口、一个写接口、一个数据接口——就能定性。

## 前置条件
- 目标可达，无需账号/Cookie/任何请求头。
- 有代理时必须 `curl --noproxy '*'`，避免代理页造成假 200/假 HTML。

## 复现步骤

```bash
# ① 确认站点默认处于「未授权」态
curl -sS --noproxy '*' https://<HOST>/api/auth/status
# → 200 {"authenticated":false,"authorized":false,"mode":"none"}

# ② 确认写/生成类接口确实做了服务端会话校验（阳性对照）
curl -sS --noproxy '*' -X POST https://<HOST>/api/trading-moment/prepare \
  -H 'Content-Type: application/json' -d '{"notes":"x"}'
# → 401 {"error":"UNAUTHORIZED"}

# ③ 同一站点的数据端点：零凭据直出
curl -sS --noproxy '*' -o mi.json -w '%{http_code} %{size_download}\n' \
  https://<HOST>/api/market-interpretation/latest
# → 200 7155
# body: {"schemaVersion":"panews.dailyMarketPulse.v2","date":"2026-10-18",
#        "title":"每日要闻速递 + 市场综合解读","marketInterpretation":{...},
#        "focuses":[4 items],
#        "quality":{"status":"passed_with_warnings",
#                   "warnings":["数据源3读取失败：HTTP 403 … coingecko",
#                               "SoSoValue未配置，BTC/ETH ETF资金流本次省略。"]}, ...}

# ④ 确认只读（写方法被框架拦）
curl -sS --noproxy '*' -X POST https://<HOST>/api/market-interpretation/latest \
  -H 'Content-Type: application/json' -d '{"x":1}'
# → 405 Method Not Allowed
```

## 判据
- 步骤 ③ 在**完全不带 Cookie / Authorization** 的情况下返回 200 且 body 含真实业务字段（AI 解读正文、focus 列表、日期）→ 鉴权缺失成立。
- 必须同时提供 ②（写接口 401）与 ④（写方法 405）对照，才能把「整站无鉴权」和「单个读端点漏加鉴权」区分开。

## 泄露面
- 内部编辑/AI 解读正文与选题（未发布内容的时间窗泄露）。
- `quality.warnings` 里的运维信息：数据源报错、第三方服务未配置（SoSoValue、coingecko 403）。
- 响应中出现的上游/内部域名（如 universal-api-dev.*）可作后续侦察入口。

## 路由发现方法
匿名可读 `/.vite/manifest.json`，从 chunk 名（如 MarketPulseWorkbench）与 bundle 字符串中提取 `/api/*` 端点清单，再逐个做①②③对照。

## 失败原因 / 常见坑
- 只看首页 UI 弹访问码就判定「整站受保护」→ 漏掉数据端点。必须直接打 API。
- 走代理导致返回统一错误页/首页 HTML，误判为 401。
- 端点可能带日期/租户变体（/latest 之外还有 /<date>），单一端点阴性不代表同类端点阴性。
- 写方法一律 405 时不要尝试升级为写入；本条只是读泄露，定 low/medium。