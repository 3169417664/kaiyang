# 同族兑换码接口限流策略分裂：/api/prepaid/query 零限流 → 兑换码可无限速枚举

## 一句话
同机同后端、同一 `code` 参数的三个兑换码入口，限流策略不一致：
- `/api/prepaid/validate`：**前 10 次放行，第 11 次起 429 TOO_MANY_REQUESTS**（窗口 ≈40s，`Retry-After` 首值 40）
- `/api/redeem/verify`：同样是 10 次/40s 窗口（FIRST_429_INDEX=11）
- `/api/prepaid/query`：**58 次实测 0 次 429**，全部 404 `CONTENT_NOT_FOUND`

⇒ `/api/prepaid/query` 是一条**无频率约束的兑换码存在性判定通道**：命中即应返回 200 + 凭据数据，未命中为 404，二者可分，且不受限流压制。

## 前置条件
- 目标 443 可达；无需认证 / Cookie / `X-Site-Assertion`，直接 POST JSON。
- 稳定单出口 IP（限流按**真实源 IP** 计数，`X-Forwarded-For` 无效）。
- 合规：这是枚举面，只做判定稳定性验证，**不要真跑字典**（本批仅 58 发采样）。

## 复现步骤

### 1) 主判据：任意 code 得到确定性二值
```bash
H=https://<API_HOST>
curl -sS --noproxy '*' -X POST "$H/api/prepaid/query" \
  -H 'Content-Type: application/json' -d '{"code":"QRYTEST0001"}'
# → HTTP 404
# {"success":false,"error":{"code":"CONTENT_NOT_FOUND","message":"未找到兑换码记录"}}
```
**无格式校验**：`{"code":""}` / `{"code":"A"}` / `{"code":"!!!"}` / `{"code":"PLJ2026AAAA0001"}` / 带横线 → 全部同一 404 CONTENT_NOT_FOUND（同码同文），说明 code 直接进查询、没有格式门。

### 2) 突发 13 发 @0.3s → 无 429
```bash
for i in $(seq 1 13); do
  curl -sS --noproxy '*' -o /dev/null -w "$i %{http_code}\n" -X POST "$H/api/prepaid/query" \
    -H 'Content-Type: application/json' -d '{"code":"QRYBURST9999"}'
  sleep 0.3
done
# → 01..13 全 404，FIRST_429_INDEX=none
```

### 3) 持续 30 发 @0.9s（27 秒窗口）→ 仍无 429
累计 58 发（13 burst + 30 连续 + 12 shared + 3 其他），**0 次 429**。

### 4) 对照组：同族接口确实挂限流（证明不是全局未启用）
```bash
for i in $(seq 1 44); do
  curl -sS --noproxy '*' -o /dev/null -w "$i %{http_code}\n" -X POST "$H/api/prepaid/validate" \
    -H 'Content-Type: application/json' -d '{"code":"AAAA-BBBB-CCCC-DDDD"}'
  sleep 1.2
done
# → 01–10=404；11=429 retry-after: 40；…24=429 retry-after: 2；25–44=404；45=429
#   分布 404×30 / 429×20，FIRST_429_INDEX=11

# 第二个同族入口同样 10 次/40s
for i in $(seq 1 42); do ... "$H/api/redeem/verify" -d '{"code":"REDEEMTEST9999"}' ... ; done
# → 01–10=404 REDEEM_CODE_NOT_FOUND；11–27=429；28–37=404；38–42=429；FIRST_429_INDEX=11
```

### 5) 头部不可绕过（证明零限流是配置缺失，不是 XFF 差异造成的假象）
在 `/api/prepaid/validate` 配额耗尽后：
```bash
# 轮换 X-Forwarded-For: 203.0.113.61–65 各 1 发
# 再去掉该头部 3 发
# → B#1–B#5 全部 429 retry-after: 41→34；C#1–C#3 全部 429
```
⇒ 限流按真实源 IP 计数，伪造转发头无效。

### 6) 桶独立（排除"打满一个桶影响全部"）
打满 `/api/prepaid/query` 后立刻单发 `redeem/verify`、`prepaid/validate`、`prepaid/redeem`、`invite-codes` → 均为正常 404/200。

## 判据表
| 接口 | 前 10 发 | 第 11 发 | 结论 |
|---|---|---|---|
| `/api/prepaid/query` | 404 | **仍 404（无 429）** | 未挂限流中间件 |
| `/api/prepaid/validate` | 404 | 429 `Retry-After: 40` | 10 次/40s |
| `/api/redeem/verify` | 404 | 429 | 10 次/40s |

## 影响与边界
- **直接影响**：`/api/prepaid/query` 构成无频率约束的兑换码存在性 oracle（404 vs 200+data），使兑换码可无限速在线枚举。
- **未验证**：本批没有命中任何真实兑换码，也没有跑字典（合规限制）。"命中即返回 200 + 凭据数据"是从接口语义推断的，需在授权范围内用自建有效码验证一次才算闭环。
- **定级 medium**：限流缺失本身不泄露数据，但它把"枚举成本"降到 0，是兑换凭证池被打穿的放大器。

## 证伪条件
若在 `/api/prepaid/query` 上出现任意一次 429 / `Retry-After`，或该接口对任意 code 都返回同一状态（无法区分存在/不存在），则本条不成立。实测 58 发 0 次 429，且响应语义明确区分。

## 失败时的常见原因
1. 走代理/换出口：限流按真实源 IP 计，出口变化会让"是否限流"的判断失真（虽然本条恰好不限流，但对照组的 429 会消失）。
2. 只测 5~10 发：阈值就在第 11 发，测少了看不出来。
3. 拿 `X-Forwarded-For` 当绕过手段：本目标按真实源 IP 计数，XFF 无效。
4. 把 `/api/prepaid/query` 的 404 当"接口不存在"：`CONTENT_NOT_FOUND` 是业务码（HTTP 404 但 body 有明确业务语义），与路由 404 不同。
5. 忽略同族对照：不做 `validate`/`redeem` 的对照，就无法区分"该接口没限流"与"全站都没限流"。

## 通用化打法
遇到"兑换码/优惠码/卡密"类接口，先做**同族限流对照**：
1. 列出同前缀下所有吃同一 `code` 参数的端点；
2. 每个端点连打 15~45 发，记录 FIRST_429_INDEX 与 `Retry-After`；
3. 找出 FIRST_429_INDEX=none 的那个 —— 它就是零成本枚举通道；
4. 再用 `XFF` 轮换 + 去头部各 3 发，排除"头部差异"造成的假象；
5. 最后做桶独立性测试，确认不是共享配额。