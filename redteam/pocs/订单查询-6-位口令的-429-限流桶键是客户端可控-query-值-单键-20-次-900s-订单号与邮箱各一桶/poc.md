# 订单查询 6 位口令的限流分桶缺陷（桶键 = 客户端可控 query）

## 1. 前置

- 目标为多品牌代充/虚拟商品平台统一后端，`POST /api/orders/query` 可达。
- **零**账号 / 零 Cookie / 零 Authorization。
- 需要两样匿名材料：
  1. `X-Site-Assertion`：`GET /api/content/site?host=<品牌站域>` → `data.siteAssertion`（约 174B，TTL 600s，字段名是 `siteAssertion`，写成 `assertion` 会拿到空串）；
  2. 一个**自控**订单号 + 下单时自设的 6 位数字查询口令（可匿名建单取得）。
- `curl -k --noproxy '*'` 直连；串行 ≥3s；**弱口令验证上限 ≤50 次/入口、≤5 分钟，禁止字典喷洒**。

## 2. 契约与请求

```bash
API='https://api.<平台域>'; SITE='<品牌站域>'
AS=$(curl -sS -k --noproxy '*' "$API/api/content/site?host=$SITE" \
     | python3 -c 'import sys,json;print(json.load(sys.stdin)["data"]["siteAssertion"])')
q(){ curl -sS -k --noproxy '*' -w '\n[http=%{http_code} %{size_download}B]\n' \
      -X POST "$API/api/orders/query" -H 'Content-Type: application/json' \
      -H "Origin: https://$SITE" -H "X-Site-Host: $SITE" -H "X-Site-Assertion: $AS" \
      -d "$1"; }
q '{"query":"<自控订单号>","password":"000000"}'   # 错口令基线
```

## 3. 判据

| 编号 | 操作 | 实测 | 含义 |
|---|---|---|---|
| 1 | 同一 `query` 键连续打 | 第 11 次 → **429 / 166B** `{"code":"TOO_MANY_REQUESTS"}` | 窗口 900s；`Retry-After` ≈ 最后一次**被计数**的尝试时间 + 900s |
| 2 | 把 `query` 从订单号换成**同单的下单邮箱** | 重新获得额度 | 订单号键与邮箱键是**两个独立桶** → 单订单合计 20 次/900s |
| 3 | 键值大小写变体（`YLJ26…` vs `ylj26…`） | 计入**同一桶** | 服务端对 query 做了大小写归一 |
| 4 | 锁定期内改用**正确**口令 | 仍 429 | 限流判定**先于**口令校验 |
| 5 | 同一出口 IP、换一个从未用过的 `query` 键 | 5 秒内 200 | 桶键**不是**出口 IP，也不是订单实体 |
| 6 | 作废（voided）订单 + 正确口令 | 200 + 整单，含 `lookupToken` 与 `redeemCode` | 订单生命周期结束后读单能力仍在 |

**量化**：6 位纯数字口令空间 10^6；按 20 次/15 分钟/单计算 → 10^6 ÷ 20 × 15min ≈ 521 天/单，故不构成可行的在线爆破，定 low。但"桶键客户端可控"意味着换键即重置配额，若同一账号/邮箱存在多笔订单，可横向叠加额度。

## 4. 常见失败原因

| 现象 | 原因 / 处置 |
|---|---|
| 404 / 89B「未找到对应订单。」 | 完全没带 `X-Site-Assertion`；先取断言 |
| 404 / 141B ORDER_NOT_FOUND | 口令错或订单不属于该租户断言；错口令与不存在单**同形**，不能当 oracle 用 |
| 400 / 117B INVALID_INPUT | 缺 `password` 字段（它是硬门槛） |
| 一直 200 | 该实例未启用限流，或换键成功（说明桶键确实客户端可控） |
| 一开始就 429 | 该 `query` 键已被别人打过；换自控单号复测 |
| 响应被代理改写/截断 | `--noproxy '*'` 直连 |
| 把 429 当"账号被锁" | 错：锁的是键，不是账号/IP；同 IP 换键仍 200 |

## 5. 关联与区别

- 同端点契约细节见 kb#28178（6 位口令为唯一硬门槛、通过后兑换长期 `lookupToken`、无口令 oracle、租户严格隔离）。**本条新增的是限流分桶维度**，不是重复：28178 记录 6 发无 429，本条给出第 11 发起 429 的分桶规则与绕过边界。
- 同族限流策略分裂（`/api/prepaid/query` 零限流 vs `validate`/`redeem` 10 次/40s）见 kb#27816，属不同接口、不同窗口。

## 6. 边界

- 仅用自控订单做有界验证（≤20 发），未对他人订单或真实口令做枚举。
- 不主张可爆破口令；只主张"限流桶键选择错误 + 状态机顺序错误 + 作废单仍可读"。