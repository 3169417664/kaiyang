# 下注接口 bonus.type 业务类型白名单缺口（500 vs 结构化 400 三态对照）

## 1. 前置

- 目标为 Rails/Devise 系博彩平台，`POST /_sb_api/api/v3/bets` 可达（主站与 api 子域同后端）。
- 一枚**自有**登录会话：Cookie `_casino_session`（JWT）。
- 一个**自有** comboboost award id（从自己的奖励列表取；不要用他人/猜测的 id）。
- 账户余额需足够覆盖最小下注额（无 bonus 对照单会真实扣款校验）。
- `curl -k --noproxy '*'` 直连；串行 ≥3s；只下最小金额、只做一次，验证完停手。

## 2. 请求

```bash
H='https://api.<平台域>'; CK='_casino_session=<自有JWT>' ; J='Content-Type: application/json'
B='{"award_id":"<自有 comboboost award id>","amount":<最小金额>,"currency":"<币种>",
    "bonus":{"type":"<TYPE>","award_id":"<自有 award id>"}}'
# 依次把 <TYPE> 换成 wager / freebet_all_win / freebet_no_risk / freebet_only_win
curl -sS -k --noproxy '*' -X POST "$H/_sb_api/api/v3/bets" \
  -H "$J" -H "Cookie: $CK" -d "$B" -w '\n[%{http_code} %{size_download}B]\n'
```

无奖金对照：把 `bonus` 字段整体去掉，其余不变。

## 3. 判据（同轮、同会话、同金额）

| 变体 | 实测 | 含义 |
|---|---|---|
| `bonus.type=wager` | **500 / 21B** 纯文本 `Internal Server Error` | 业务类型分发走到未实现/未捕获分支，异常外泄为裸 500（无 JSON 信封） |
| `freebet_all_win` | 400 / **71B** / md5 `1347bfdb…` `{"code":123,"message":"error.validation.bonus_validation"}` | 类型在枚举内，被业务校验正常拒绝 |
| `freebet_no_risk` | 同上 400/71B | 同上 |
| `freebet_only_win` | 同上 400/71B | 同上 |
| 无 bonus 对照 | 400 / **195B** / md5 `d1885497…` `{"code":103,"message":"platform_error",…,"error.platform.insufficient_funds"}` | 证明请求确实进入资金校验层（不是全站 500） |

**状态无污染判据**：立刻回读 `GET /_sb_api/api/v3/bets`（同会话），`total=1`，唯一落库的是无 bonus 对照单，且该单 `bonus=null`；三个 freebet 与 wager 变体均未产生注单、未改余额。

## 4. 常见失败原因

| 现象 | 原因 / 处置 |
|---|---|
| 400 award 校验失败 | award id 不属于当前账号或已用尽；换成自己可用的 comboboost award |
| 400 bonus_validation 但 wager 也应如此 | 该实例已把 `wager` 加入白名单；本条不成立 |
| 500 但 body 是完整 JSON/堆栈 | 该实例把异常转成了业务错误；记录为"异常规范化"而非漏洞 |
| 500 但无状态可回读 | 说明落库发生在异常前，属更严重问题，需按写面复核（本条实测无落库） |
| 无 bonus 对照也是 500 | 会话/请求体格式错，先修基线 |
| 响应被 CF 改写 | `--noproxy '*'` 直连核验原始 body 长度与 md5 |

## 5. 影响

- `bonus.type` 的业务类型枚举与下注主流程耦合不一致：未知/未实现类型进入未捕获异常，返回裸 500，可被用于探测内部业务分支与触发错误日志噪音。
- 未造成资金变动、未产生注单、未污染状态，故定 low（app-audit / unhandled-exception）。

## 6. 边界

- 仅使用自有账号与自有 award id、最小金额；总注单数 ≤2，验证后即停。
- 不主张可借此伪造奖金、叠加奖励或绕过资金校验 —— 三个 freebet 型均被结构化拒绝。