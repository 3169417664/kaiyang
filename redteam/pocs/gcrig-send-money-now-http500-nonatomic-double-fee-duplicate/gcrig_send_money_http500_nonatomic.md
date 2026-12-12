# GCRIG send-money/now：HTTP 500 但账务已提交（非原子写）

## 结论

- 端点：`POST https://gcrig.com/account/user/send-money/now`
- 现象：**HTTP/2 500 "Server Error"（固定 5199B，无 Location）**，但服务端已完整落账。
- 根因形态：扣款 / 记流水 / 收款方入账 先执行，异常在响应渲染（或事务提交后）抛出，接口用 500 表达失败 → 响应与账务不一致。
- 附加缺陷：手续费 5% 且在 **Wallet** 与 **Funding** 两个余额桶**各扣一份**，单笔自转实际损耗 10%。
- 附加缺陷：`_token` 无一次性消费，重复提交每次都会成交 → 重复流水、重复扣款、收款方重复入账。

## 前置条件

1. 已注册且邮箱验证的普通用户会话：`Cookie: gcrig_session=...; XSRF-TOKEN=...`（表单 token 另取）。
2. 账户 `transfer_status` 开启。
3. 余额足够：实测 amount 有效区间约 **$5 – $500**，`amount=4` → 302 拒绝；`amount=505`（>余额）→ 302 且余额零变化。
4. 需要页面 `_token`（同一 token 全程可用，不轮换）。

## 复现步骤（实测原始请求）

### 0) 取 token 与余额基线

```bash
BASE=https://gcrig.com
COOKIE=cookies.txt

curl -s -b $COOKIE -c $COOKIE "$BASE/account/user/send-money" -o form.html
# → 200，约 67066B
TOKEN=$(grep -o 'name="_token" value="[^"]*"' form.html | head -1 | sed 's/.*value="//;s/"//')
echo $TOKEN      # 形如 7RWFMi9ZbV30...

curl -s -b $COOKIE "$BASE/account/user/dashboard" > dash_before.html
# 记录 Wallet / Funding 当前数值
```

### 1) 自转一笔（amount=10，收款人填本人邮箱）

```
POST /account/user/send-money/now HTTP/2
Host: gcrig.com
Cookie: gcrig_session=<REDACTED>; XSRF-TOKEN=<REDACTED>
Content-Type: application/x-www-form-urlencoded

_token=<TOKEN>&preview_confirm=0&country=US&currency=USD&amount=10
&email=<SELF_EMAIL>&account_holder=Qa+Tester&bank_name=JPMorgan+Chase
&routing_number=012345678&account_number=0011223344
&account_type=checking&recipient_address=test&description=zz9_7007
```

响应：

```
HTTP/2 500
content-type: text/html; charset=UTF-8
content-length: 5199

<title>Server Error</title> ... Server Error
```

### 2) 回读对账（判据所在）

```bash
curl -s -b $COOKIE "$BASE/account/user/dashboard"        # 200 / 64110B
curl -s -b $COOKIE "$BASE/account/user/send-money/log"
```

实测变化：

| 位置 | 前 | 后 | 差 |
|---|---|---|---|
| Wallet | 201004.00 | 201003.50 | -0.50 |
| Funding | 200999.00 | 200998.50 | -0.50 |

Recent Transactions 新增：

```
Txn: TRXBF3MA4DYOM  Credit +$10  Completed
```

### 3) 手续费结构验证（amount=252）

```
Wallet   504.50 → 491.90   (扣 264.60 后再自转回补 252，净 -12.60)
Funding  499.50 → 486.90   (净 -12.60)
```

`12.60 = 252 × 5%`，两个桶各扣一次 → 单笔自转净损耗 `25.20 = 10%`。

### 4) 重复提交（用户重试的放大路径）

同一 `_token`、10s 间隔，提交 5 次 `amount=10`：

- 5 次响应全为 **500 / 5199B "Server Error"**；
- 5 次各自生成一条 `Debit - 10 USD Charge 0.5 USD Status Success`：
  `TRXSYTV0Z456C` / `TRXMWYCHEQARW` / `TRXHMWJ0Y3MF0` / `TRXKDPHFZPNZG` / `TRXZFRA7UJDGJ`；
- 收款方 B 的 Wallet `$5.00 → $15.00 → $25.00`、Funding `$0.00 → $10.00 → $20.00`。

## 判据（三条同时成立）

1. POST 返回 **500**，且没有 Location、没有业务错误文案；
2. `dashboard` 的 **Wallet 与 Funding 各**减少 `amount × 5%`；
3. 流水日志新增对应 `Status Success` 的 Debit/Credit 记录。

## 防误判

- **信道对照**：`GET /account/README.md` → 200（4047B）；`GET /account/zz9_nope` → 404（5061B）。两者正常说明 500 来自业务层而非代理/链路。
- **逐分比对并重复 2–3 次**，避免把余额抖动当成落账。
- 不要用「响应码」判定成败；本类站点的 500 既可能是真失败，也可能是成功后抛错。

## 失败常见原因

| 现象 | 原因 |
|---|---|
| 302 回表单 | `amount < 5` 或 `amount >` 当前余额；或 `transfer_status` 未开启、邮箱未验证 |
| 419 | `_token` 缺失/过期 |
| 走 JSON 校验分支 | 多带了 `X-Requested-With: XMLHttpRequest` 或 `Accept: application/json` |
| 余额完全无变化 | 请求被前置校验拦下（302），并非「落账后 500」 |

## 影响

- 用户看到 500 会重试 → 重复流水 / 重复扣手续费 / 收款方重复入账（自转时等于自我损耗）。
- 对账口径失真：外部监控按 HTTP 状态统计会显示「全部失败」，而资金已动。

## 关联

- 余额门槛的解除链：Laravel APP_KEY 复用 + 无凭证充值（见本知识库 gcrig / Laravel APP_KEY 相关条目）。
- 同产品其它模块：`/account/user/deposit/now`、`/account/user/withdraw/details/{id}`、`/account/user/kyc-submit`。
