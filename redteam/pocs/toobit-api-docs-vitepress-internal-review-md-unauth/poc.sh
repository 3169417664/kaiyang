# Toobit api-docs.toobit.com —— VitePress 内审 Review 文档匿名可读

## 现象
`plans/openapi-doc-optimization-review.md` 属内部审阅稿，却被 VitePress 一并编译进公开构建，
匿名访问即返回全文 36601B。无需 Cookie / tb-* 签名 / API Key。

## 复现（2026-11-12 10:28 CST 实测，真实 DNS 直连）

### 0) 前置检查：确认是 VitePress 且拿构建清单
```bash
curl -sS --noproxy '*' -H 'User-Agent: Mozilla/5.0' \
  https://api-docs.toobit.com/ -o root.html
# → HTTP/2 200, 25031B, <title>toobit API Documentation</title>
grep -o '"[^"]*\.md":"[^"]*"' root.html | sort -u
# 命中："plans_openapi-doc-optimization-review.md":"BhPQkEG2"
#      ← 出现该 key 就证明这个内部 md 已被打进公开构建
```

### 1) 直取内审文档
```bash
curl -sS --noproxy '*' -D hdr.txt -o doc.html \
  https://api-docs.toobit.com/plans/openapi-doc-optimization-review.html
# → HTTP/2 200
#   content-type: text/html; charset=utf-8
#   content-length: 36601
#   <title>OpenAPI 规范化 — api-docs 调整清单（Review 用） | toobit API Documentation</title>
```
去掉 `.html`（`/plans/openapi-doc-optimization-review`）同样 200 / 36601B（VitePress 路由行为）。

### 2) 泄露内容样本（正文原文摘录）
- 依据与仓库路径：
  - `openapi/.kiro/specs/openapi-optimization/requirements.md`
  - `design.md`、`open-api`、`broker-common`
  - “本文档依据 …… 整理，供审阅；确认后再改对外文档”
- 服务端实现类名：
  - 合约 V2：`FuturesOrderV2Controller`、`FuturesAlgoOrderV2Controller`、`FuturesAccountV2Controller`
  - 账户流水 V2：`AccountV2Controller` → `GET /api/v2/account/balance-flow`
  - 验签 + 限频 Header：`OpenApiInterceptor`、Lua 限频脚本
  - JSON body：`CachingBodyFilter`（open-api）
- 尚未对外发布的 v2 接口清单：
  - `POST /api/v2/futures/leverage`
  - `GET  /api/v2/account/balance-flow`
  - `POST /api/v2/spot/batch-orders`
  - “`POST /api/v2/spot/batch-orders` 需求曾写；代码若未上线则 changelog / v2 专章不列”
- 发布口径：“未公开接口 不写入 api-docs”

## 判据
三条同时成立即成立：
1. 首页 `__VP_HASH_MAP__` 中出现该 `.md` 的 key（说明是构建残留，不是猜测路径）；
2. 文档页 HTTP 200 且 content-type 为 `text/html`，正文就是该 md 的渲染结果（不是 SPA 兜底页）；
3. 正文含内部仓库路径/实现类名/未发布接口/“供审阅”字样，明确属内部稿而非对外公开产物。

## 收割正则
```bash
grep -oE '(GET|POST|PUT|DELETE) /api/v[0-9]+/[A-Za-z0-9/_{}.-]+' doc.html | sort -u
grep -oE '\b[A-Z][A-Za-z0-9]*(Controller|Filter|Interceptor|Service)\b' doc.html | sort -u
grep -oE '[A-Za-z0-9_./-]*\.kiro/[A-Za-z0-9_./-]+' doc.html | sort -u
```

## 失败/证伪
- grep 不到 `.md` key → 该页没进构建（或换 hash map 形式），不是路径问题。
- 200 但正文与首页同构/体积相近 → SPA 兜底页，误判。
- 走了 HTTP 代理或 `--resolve` → 可能命中别的边缘/挑战页；必须 `--noproxy '*'` + 真实 DNS。
- 若页面被显式标注为对外公开产物，且不含内部路径/类名/未发布接口 ⇒ 结论作废，降级为公开文档。

## 影响边界
无凭据、无用户数据、无资金动作；价值在情报：未上线 v2 接口 + 服务端实现类名，
可直接喂给后续未授权/参数推断/限频绕过测试（优先级排序用）。
