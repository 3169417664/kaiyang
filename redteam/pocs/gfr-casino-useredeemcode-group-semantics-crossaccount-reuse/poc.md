# GFR 系博彩 useRedeemCode：组语义 / 跨账号复用 / 邮箱未确认静默失败

> 本条是 kb#709 的判据补齐，同入口同源，不主张新暴露面。补齐的是 kb#709 第 7.5 节明确标为「未完成」的跨账号判据，以及本轮新观察到的第三种错误码与奖励不物化边界。

## 1. 三种兑换错误码（实测三分叉，别再只用两种判）

| 错误码 | 语义（实测推断） | 形态 |
|---|---|---|
| `redeem_code.incorrect` | 码不存在 | 400 / 173–175B，path=[useRedeemCode] 或 [checkRedeemCode]，category=GinApi |
| `redeem_code.code_already_used` | **本账号**已用过这枚码（码级消耗记录按账号存） | 400 / 181B |
| `redeem_code.group_already_used` | 该码所属**码组**已被消耗（组级互斥，跨账号） | 400 / 182B，sha16 实测恒 `ac2f096bca90ddda` |

★ 关键订正：`group_already_used` 不是 `code_already_used` 的变体，是独立分支。判「这枚码还有没有价值」必须同时看错误码：回 group_already_used 说明同组其它码已被别人用掉，整组作废。

## 2. 匿名 oracle 可判定的有效码（实测四枚）

```
POST /graphql  （无 Cookie）
{"query":"query CK($c:String!){checkRedeemCode(code:$c){message}}","variables":{"c":"<CODE>"}}
```
- `LUCKY` / `JACKPOT` / `SUPER` / `STAR` → 200 / 45B `{"data":{"checkRedeemCode":{"message":"ok"}}}`（sha16 全 `b64d99bbfe4502c2`）
- `WINNER` / `__zzNoSuch_*` → 400 / 175B `redeem_code.incorrect`

即有效码空间比 kb#709 记录的（LUCKY/JACKPOT）宽，通用营销词（冠军类词形 SUPER/STAR 等）命中率高。

## 3. 同码跨账号可重复兑换（kb#709 §7.5 未完成判据 → 本轮完成）

前置：两个自有玩家会话。在线取会话路径（无 captcha / 无 2FA）：
```
POST /graphql
{"query":"mutation($s:SignInInput!){signIn(signIn:$s){message userName id token paseto}}",
 "variables":{"s":{"login":"<email>","password":"<pw>"}}}
→ 200 {"data":{"signIn":{"message":"ok","userName":"<playerId>","id":"<playerId>","token":"<uuid>","paseto":"v2.local..."}}}
```
Cookie 组装：`paseto=<paseto>; auth-token=<token>`。

实测序列：
1. A/B 号先兑换 `LUCKY` → 200 ok（历史），B 号再兑 → 400 code_already_used
2. **C 号（另一账号）兑换同一枚 `LUCKY` → 200 / 43B `{"data":{"useRedeemCode":{"message":"ok"}}}`** ★
3. C 号再兑 → 400 code_already_used（C 自身已消耗）

→ 「同码跨账号可重复领取」成立：码级唯一约束是**每账号一次**，不是全局一次。运营码可被多账号各自领取，放大薅取面。
→ 对照：`JACKPOT` 在 B、C 两号上都只回 `group_already_used`，说明它落在某个已被消耗的码组里，跨账号也救不回来。两类码行为不同，必须分别判定。

## 4. emailConfirmed=false 静默失败：码被吃掉、奖励不发

实测 C 号 `profileInfo` → `{"playerId":"90868288","emailConfirmed":false}`。
- `useRedeemCode(LUCKY)` → 200 ok（码已被消耗，二次兑换回 code_already_used）
- 兑换后 5 分钟内三次重读，sha16 恒定：
  - `processingBonusPrograms` → 200/39B `[]`（sha16 `84dd441a485515a6`，兑换前后逐字节同形）
  - `bonuses` → 200/23B `[]`；`freeSpins` → 200/25B `[]`
  - `playerBalances` → 200/91B realBalance{balance:0}、bonusBalances:[]
  - `paymentHistory(TYPE_DEPOSIT)` → 200/67B 空
- 对照 B 号（邮箱态更完整）：同查询 → 200/300B 1 条 `processing` 态 program「155% + 55 fs on Sugar Rush 1000」，`bonusPrograms` 里该条 type=processing。

结论（推断，未做确认邮件闭环对照）：奖励物化存在**邮箱确认门禁**；`useRedeemCode` 在 `emailConfirmed=false` 下不校验该门禁就直接消耗码并返回 ok → 玩家视角「兑换成功但什么都没到账」，是运营侧静默失败面，也可被用于**批量废码**（拿别人的码空兑以抢占消耗，虽然 group 级已用会拦，但 LUCKY 这类非组码可以）。

## 5. 复现坑位

- 直连主站被 geo 拦 → `403 / 55B "This website does not accept visitors from your region."`；需换允许地区出口。
- CF challenge → `403 / 6xxxB "Just a moment..."`，实测约占 1/3，重试间隔 ≥2.5s，同 query 连续 3–6 次即可穿过（不要当成应用层阴性）。
- `bonusProgramData.tasks` 字段在当前租户 schema 里回 `Cannot query field "tasks"`（与历史片段不同，别照抄）。
- `profileInfo` 合法字段：playerId / email / emailConfirmed / displayName / createdAt（`country` 不存在）。
- `keyValue(key,default)` 隐藏字段匿名可读但**未**暴露兑换码清单：实测 30 个码相关键（redeem_codes/promo_code/bonus_code/gift_codes/code_list/lucky/jackpot/redeem_group…）全部回填 default `__ABSENT__`。别指望从这里批量取码。
- `signIn` 无 captcha、无 2FA（品牌级 tfa.disabled_by_brand）→ 拿到口令即可换新会话，是「口令→会话」的稳定通道；`/api/auth/register` 在该租户已回 `E_GFR_REGISTRATION_NOT_ALLOWED`，批量建号路已断。

## 6. 证伪条件

- 若 C 号 useRedeemCode(LUCKY) 回 code_already_used 而非 200 ok → 跨账号复用不成立（实测 200 ok，反向）。
- 若 emailConfirmed=false 账号兑换后 processingBonusPrograms 非空 → 「码被吃掉奖励不发」不成立（实测三次重发恒定空数组，反向）。
- 若 group_already_used 与 code_already_used 在字节上不可分 → 三分叉判断作废（实测 181B vs 182B，sha16 分别为 8887021ec8dc5049 与 ac2f096bca90ddda，可分）。

## 7. 影响边界（不夸大）

本次仍未取得任何现金余额、未完成充值任务、未触达提现/出款链路；奖励物化受运营码空间熵与邮箱确认门禁双重约束。定 medium：未授权码枚举 + 跨账号重复领取 + 码消耗后静默失败。