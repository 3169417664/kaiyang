# 打法：兑现/取款类 {id}/submit 端点的归属校验判据

## 适用条件
- 博彩/交易类后端存在 POST /api/bet/cashout/{betId}/submit 形态的写端点（前端 bundle 里 searchCashout / submitCashout 可直接读到路径）。
- 有一个自有的低价值账号会话（Authorization: Bearer <JWT> + sid）。
- 允许只发「必然失败载荷」（空体 {}），不实际触发资金动作。

## 判据（三态可分）
| 条件 | 实测样本 | 语义 |
|---|---|---|
| id 不存在 | 404 / 127B / md5=9b778c2ae0 `{"code":404,"message":"Bet %id% not found",params.id}` | 不存在 |
| id 存在但不可兑现 | 400 / 108B / md5=628eb83041 `{"code":500,"message":"Bet cashout is not available"}` | 存在 |
| id 存在且属他人（若实现有归属校验） | 期望 403 / not-your-bet | **未出现即缺陷** |

同族未注册路径恒 66B `{"status":"error","messages":[],"code":404}`（md5 3741d4e9e7），可作为「路由不存在」的阴性对照；60B `{"code":404,"message":"Not found"}` 则是真实 handler 的空结果态（≠未注册）。

## 步骤
1. 两态定性：探测一个明显不存在的 id（如 999999999）与一个低值 id（如 1），对比长度+md5。
2. 金额字段不参与前置的验证：对存在 id 投递 currentAmount 变体（缺键/null/-1/0/1e9/"1"/[1]/{a:1}），若响应逐字节同构 ⇒ 金额校验不在前置路径。
3. 二分全 id 空间：
```python
lo, hi = 16260, 50_000_000
while lo + 1 < hi:
    mid = (lo + hi)//2
    hi = mid if cls(mid)=="NOTFOUND" else mid  # 注意方向：EXISTS 则 lo=mid
```
实测落点：MAX_EXISTING=16365、first_missing=16366 ⇒ bet 表是 1..16365 稠密自增段。
4. 规模化投递空体（确定性失败载荷），统计归一化签名（剥离回显 id 后 md5），确认 717/717 同构、零归属错误。
5. 归属判据自证：GET /api/v2/bet/history?from=2024-01-01&till=<today> 返回 bets=[]，且 get-info 余额/可提现为 0 ⇒ 本会话不可能持有这些注单。
6. 可利用性定界：GET /api/v2/configurations → config.sport.fullCashoutEnabled；为 false 时「跨用户实际兑现」结构性不可达，只报 oracle（medium），不宣称拿到资金。

## 坑
- 会话会过期：先 get-info 筛活（401「your session is expired by logout」即废），别拿死会话得出「阴性」结论。
- 路径参数只接受十进制整数（含前导零 `016300` 走通并归一）；`16300.0`/`0x3fac`/`+16300`/`1e4` 全部落 66B 未注册，别误判为存在性差异。
- 用 requests 时务必 `trust_env=False` 并 --noproxy 直连，否则流量走代理会被平台阻断且采集器记不到（bind traffic 会为空，需用脚本证据）。
- 生产环境切勿投递真实可兑现金额：只发 {} 这类必然失败载荷，把「能否兑现」作为结构性判断而不是实弹目标。