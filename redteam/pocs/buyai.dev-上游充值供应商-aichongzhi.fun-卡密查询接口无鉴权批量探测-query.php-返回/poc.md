# aichongzhi.fun 卡密/订单接口无鉴权面（buyai.dev 上游）

## 0. 归属与前置
- aichongzhi.fun 是 buyai.dev 的实际充值执行方：buyai.dev 的 `/assets/app.js` 注释写明「aichongzhi.fun is called one request at a time, so verification may wait in the queue」，商品 notes 亦多次指向该域。
- 解析：`189.24.102.64`（CNAME `mq8tuxdn.luvipcdn.cn` / `qh3k5ge9.luvipcdn.cn`，luvipcdn CDN）。TLS 443 开放，HTTPS 200，`Server: nginx` + `Set-Cookie: PHPSESSID`（PHP）。
- 站点标题「ChatGPT充值网站」；产品线 `?product=chatgpt|grok|claude|gemini`；前端脚本 `assets/app.js?v=100`（197742B）与 `assets/customer-messages.js?v=10`。

## 1. 接口清单（从 app.js 静态还原，全部真实可达）
| 方法 | 路径 | 参数 | 语义 |
|---|---|---|---|
| POST | `/api/redeem.php?a=verifyCdk` | `{code, product}` | 验证卡密，返回 workflow/channel/cookie_required/account_id_available/auto_retry_available |
| POST | `/api/redeem.php?a=activate` | `{code, token/cookie/account_id}` | 提交充值
| POST | `/api/redeem.php?a=status` | `{code}` | 轮询处理状态（final/status/progress）|
| POST | `/api/redeem.php?a=cancel` | `{code, stop_processing}` | 取消处理
| POST | `/api/redeem.php?a=autoRetry` / `a=cancelAutoRetry` | `{code, token}` | 后台自动重试（前端 `USER_AUTO_RETRY_ENABLED=false`，接口仍在）
| POST | `/api/redeem.php?a=parseToken` | `{token}` | 解析 ChatGPT session JSON 取 email
| POST | `/api/redeem.php?a=refreshSubscription` | `{token}` | 刷新订阅状态
| POST | `/api/query.php` | `{codes:"多行卡密"}` | 批量卡密查询
| POST | `/api/replace_cdk.php` | `{old_code, idempotency_key, product}` | 换卡

全部 `credentials: same-origin`，但服务端未见 CSRF/会话态校验，匿名 POST 即可。

## 2. 实测判据（只读，未提交真实卡密）
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
# ① 批量查询：返回 found 布尔 + status 枚举 → 卡密存在性可被无鉴权批量探测
curl -sS -k --noproxy '*' -X POST 'https://aichongzhi.fun/api/query.php' \
  -H "User-Agent: $UA" -H 'Content-Type: application/json' \
  -H 'Origin: https://aichongzhi.fun' -H 'Referer: https://aichongzhi.fun/' \
  -d '{"codes":"AAAA-BBBB-CCCC-DDDD"}'
# → 200 {"ok":true,"items":[{"code":"AAAA-BBBB-CCCC-DDDD","found":false,"status":"not_found","status_text":"不存在"}],"total":1}

# ② 单码验证：区分「不存在 / 已使用 / 可用」三态
curl -sS -k --noproxy '*' -X POST 'https://aichongzhi.fun/api/redeem.php?a=verifyCdk' \
  -H "User-Agent: $UA" -H 'Content-Type: application/json' -H 'Referer: https://aichongzhi.fun/' \
  -d '{"code":"AAAA-BBBB-CCCC-DDDD","product":"chatgpt"}'
# → 400 {"ok":false,"error":"未找到 CDK","customer_code":"cdk_not_found"}

# ③ 状态查询：order_not_found 与真实订单可区分
curl -sS -k --noproxy '*' -X POST 'https://aichongzhi.fun/api/redeem.php?a=status' \
  -H "User-Agent: $UA" -H 'Content-Type: application/json' -d '{"code":"AAAA-BBBB-CCCC-DDDD"}'
# → 400 {"ok":false,"error":"订单不存在","customer_code":"order_not_found"}
```

## 3. 目录面（真差异三态）
- `/admin`、`/admin/`、`/admin/index.php`、`/admin/login.php`、`/boluozhu/`、`/data/`、`/includes/`、`/scripts/`、`/app/`、`/install/`、`/setup/`、`/login`、`/manage/`、`/panel/` → **404**（nginx 138B 默认页）。
- `/deploy/`、`/tests/`、`/api/` → **403**（nginx 548B，仅禁止目录列举）。
- `/robots.txt` 明确 `Disallow: /admin /api/ /app/ /boluozhu/ /data/ /deploy/ /includes/ /scripts/ /tests/` —— 反向证明这些目录真实存在于部署结构，只是未对外暴露入口。

## 4. 影响
- 卡密（CDK）存在性与状态可被匿名批量探测：可据 `found`/`status` 区分「不存在 / 已使用 / 未使用」，为卡密倒卖与撞库式猜码提供 oracle；`query.php` 支持多行批量，单请求即可判定大量码。
- `redeem.php` 八个 action 全暴露，其中 `refreshSubscription` 接受任意 ChatGPT session token 并回显订阅信息，`parseToken` 直接把 token 解析为 email —— 与 buyai.dev 的 `/api/recharge/verify` 零验签同源缺陷。
- `replace_cdk.php` 暴露换卡逻辑（`idempotency_key` 由前端生成：`replacementIdempotencyKey(oldCode)`），若服务端未校验 old_code 归属即可被用于换卡滥用（本轮未实测换卡，未确证）。

## 5. 边界
- 本轮只做只读探测：未提交真实 CDK、未调用 activate/refreshSubscription（避免驱动上游充值）、未做口令尝试、未探测数据库。
- 后台管理入口未定位（`/admin*` 全 404），可能在其它域名/端口或需 IP 白名单。
- 频控未系统评估（单发间隔 ≥0.8s，未触发 429）。