# platform 系博彩平台 change-currency 并发竞态 → 账户永久 500

## 前置条件
- 一个可用的**自有** platform 账号（JWT Bearer + `sid`）；本族经 altcha PoW + `POST /api/v2/registration` 可现场注册。
- 直连源站：`curl --noproxy '*'` / `requests(trust_env=False)`，不走代理。
- **必须** `threading.Barrier` 让 N=30 线程真正同刻起跑；串行或低并发不触发（实测单端点 N=200 并发也不坏）。

## 触发
```python
barrier = threading.Barrier(30)
# 30 线程同刻发：
#   POST /api/v2/user/details/change-currency
#   Authorization: Bearer <A_JWT>
#   sid: <A_sid>
#   Content-Type: application/json
#   {"currency":"CZK"}
```
实测总耗时约 0.49s → **4×200**（4 条响应同 mainAccount.id，如 326112 CZK）+ **26×500**：
```json
{"status":"error","code":500,"message":"Something went wrong (event id: <32hex>)","sentryEventId":{}}
```
26 条 500 的 event id 各不相同 ⇒ 各自独立的源站未处理异常。

## 判定（后果：永久损坏）
触发后立刻及之后 60 秒内连续 6 次重试，同一会话对以下端点全部 **500 / 126B**（event id 每次不同，非缓存）：
- `GET /api/v2/user/get-info`
- `GET /api/v2/payment/history`
- `GET /api/v2/user/statistics`
- `GET /api/v2/user/accounts`
- `GET /api/v2/user/statistics/<uid>`
- `GET /api/v2/user/preferences/get`
- `GET /api/v2/user/profile`
- `GET /api/v2/configurations`
同一刻匿名 `GET /api/v2/configurations` → 200 / 7909B（对照正常）。

再并发 30 次 change-currency → 30×500，账号未恢复（写入无法修复）。

## 归属判定（必做，否则会把「路由坏了」当结论）
同一 URL 同刻头矩阵：
| 凭据 | 结果 |
|---|---|
| 无凭据 | 200 / 7909B |
| 仅 A.sid | 200 / 7909B |
| A.token + A.sid | **500 / 126B** |
| A.token + B.sid | **500 / 126B** |
| B.token + A.sid | 200（返回 B 数据） |
| B.token + B.sid | 200 |

⇒ 500 只随 A 的**用户身份**出现，换 token 或换 sid 都无法绕过/修复 ⇒ 被写坏的是 A 的用户/账户记录本身。

## 对照（区分「并发效应」与「端点固有行为」）
- 串行 30 次 change-currency{CZK} → 30×200，30 条响应回同一个 mainAccount.id，回读 n=2 无重复账户。
- 单端点 N=200 并发同币种 → 200×200，account n=2、dup={}，账号完全正常。
- 跨币种 15×CZK + 15×USD 同步 → 26×200+4×500，最终每币种仅 1 个账户，账号正常。
- 混合并发写（10×change-currency + 10×save-phone + 10×toggle-bonus-in-cashier，Barrier 同步）→ 14×200 + 16×500，随后 get-info 永久 500（案例 2，可复现）。
- 命中率：6 个并发账号中 2 例（如 uid 324642、324658）永久损坏 ⇒ 非确定性竞态窗口，但一旦命中不可自愈。

## 影响边界（如实声明）
- 只能由账号本人对**自身**账号触发（自有 JWT/sid），未观察到跨账号或平台级影响，故定 medium。
- 后果是该用户全部业务读面（含 payment/history、statistics、accounts 等资金相关读面）永久不可用，平台无自动修复路径（无 `/api/v2/auth` 重新登录路由，返 66B 路由未注册；换 session 无效），只能人工/后台修数据。
- 未取得余额、单据或跨用户数据，**不构成**上分/调账原语。

## 失败时的常见原因
1) 串行或低并发 → 不触发；必须 Barrier 同刻且 N≥30。
2) 命中若干 500 但回读一切正常 → 只是瞬时错误，未落成不一致状态，不算命中。
3) 回读 500 只在某一 token 上 → 先跑头矩阵确认是身份绑定，而不是会话/网关问题。
4) 走代理或中间层改写 → 用 `--noproxy '*'` 直连；换出口后 sid 可能失效，需重新取 sid。
5) 400/422 而非 500 → 该部署已加并发锁/事务校验，本条不成立。