# /games/updateAccount 恒 500 + 0B：PHP-FPM 未捕获致命错误（零状态写入）

## 前置
- 目标为 `POST /api/v1/index.php` + `module=` 参数路由的 PHP 多租户网关（响应统一包裹 `{"status":"SUCCESS|ERROR","data":...,"timestamp":"...","runTime":N}`）。
- 一个该租户的 `merchantId` + 有效会员 `accessId`/`accessToken`（纯 form body 参数，无 Cookie；重复 login 会互踢旧 token）。
- **必须用该 merchantId 自己的 API Host**（不是站点主域），并从 GET `/?merchantId=<MID>` 的内联 `var CONFIG` 取；直连源站需 `--resolve <API_HOST>:443:<ORIGIN_IP>` + `-H "Host: <API_HOST>"`。
- 串行 ≥2s；只做点值复现，不做批量。

## 复现
```bash
BASE='https://<API_HOST>'; R="--resolve <API_HOST>:443:<ORIGIN_IP>"
MID='<merchantId>'; AID='<accessId>'; TOK='<accessToken>'; SITE='<siteCode>'; GACC='<自建游戏账号>'

# ① 主请求（命中：HTTP 500 + Content-Length: 0，无 body）
curl -sk --noproxy '*' $R -D - -o body.bin -X POST "$BASE/api/v1/index.php" \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data "module=/games/updateAccount&merchantId=$MID&action=UPDATE&site=$SITE&username=$GACC&accessId=$AID&accessToken=$TOK&callback=1"
wc -c body.bin        # 期望 0

# ② 同 handler 族对照（必须 200 + 平台 JSON 信封）
curl -sk --noproxy '*' $R -X POST "$BASE/api/v1/index.php" \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data "module=/games/getGameAccount&merchantId=$MID&accessId=$AID&accessToken=$TOK"
#   期望 200 {"status":"SUCCESS","data":[],"timestamp":"...","runTime":N}

# ③ 零状态写入对照：先存基线，主请求后再取一次，逐字节比对
curl -sk --noproxy '*' $R -X POST "$BASE/api/v1/index.php" \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data "module=/users/syncData&merchantId=$MID&accessId=$AID&accessToken=$TOK" -o before.json
#   ...重放 ①...
curl -sk --noproxy '*' $R -X POST "$BASE/api/v1/index.php" \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data "module=/users/syncData&merchantId=$MID&accessId=$AID&accessToken=$TOK" -o after.json
cmp before.json after.json && echo "NO_STATE_WRITE"
```

## 判据
- **命中**：主请求 `HTTP 500` 且 `Content-Length: 0`、无任何 JSON 信封 → PHP-FPM 未捕获致命错误（`display_errors` 关闭时典型 0B 500）。
- **必须排除整站故障**：同 `index.php` 的其他 module 返回 200 + 正常信封；否则 500 可能只是网关/后端整体宕机。
- **必须排除平台错误契约**：该平台业务错误恒为 HTTP 200 + `{"status":"ERROR",...}`；凡是 200 的"参数错"都不是本缺陷。
- **必须证明零写入**：`/users/syncData`（或任一同租户只读快照）前后逐字节一致，且目标对象列表无新增/变更。
- 两账号 × 两站点稳定复现 → 该 action 稳定崩（不是偶发）。

## 影响与边界
- 影响：该功能不可用（可用性）+ 参数层输入校验缺口；崩溃发生在业务处理前，**无数据写入、无报错回显、无堆栈**。
- 不可升级为 RCE / SQLi / 越权：0B 响应不含路径、不含 SQL 报错；不同参数变体（缺参/空值/超长）仍是同形 500，仅证明类型/必填校验缺失。
- 定级 medium（功能中断 + 健壮性）。

## 常见假阴性 / 坑
1. 打了站点主域而不是该 merchantId 的 API Host → 404/SPA 兜底，误判"接口不存在"。
2. accessToken 被同账号新 login 踢掉 → 返回鉴权类 ERROR（200 信封），不是 500。
3. 前置代理把 500 改写成 502/000 → 必须 `--noproxy '*'` + `--resolve` 直连源站。
4. 拿"200 + status=ERROR"当"没崩"：本缺陷的唯一判据是 **500 + 0B**。
5. 只发一次就下结论：需两个账号、两个站点交叉复现，排除单账号脏数据。