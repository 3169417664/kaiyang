# PROMOFE 派奖族：尾斜杠跳会话闸 + 类型错 DTO oracle（88tvb.win 实测）

## 一、尾斜杠跳 #385（族级属性，4/4 复现）

```
POST /wps/relay/PROMOFE_claimFreeSpinTicketV2      {}  → 401/87  #385 login.not.session   x-module-id: REWCEN3
POST /wps/relay/PROMOFE_claimFreeSpinTicketV2/     {}  → 400/131 #1171 missing_required_parameter   x-module-id: 缺失
```
同上：`claimScore`、`claimTgRaffle`（→ #766）、`startPreRegisterRewardSession`。
`startPreRegisterRewardSession` 甚至连 canonical 形态都直接 400/#1171（本族唯一无会话闸者）。

判读要点：
- **`x-module-id` 响应头消失 = 已绕过会话分发层**，进入 controller 的 DTO 绑定/参数校验阶段。
- 杜撰名 `PROMOFE_zzzNotAMethod/` → 400/128 #543 function.not.available，与 #1171 明显不同档，可作负对照。

## 二、类型错 oracle 还原必填键（19 键单变量）

对 `claimFreeSpinTicketV2/` 逐键投 `{"<key>":{}}`：

| 键 | 结果 |
|---|---|
| `transactionId` | **400/132 #766 request_param_err** ★唯一跃迁 |
| promotionId / promotionCode / ticketId / uuid / id / code / customer_id / customerId / customerName / rafflePromotionId / raffleScheduleId / type / device / platform / amount / score / spinCount / merchantCode | 400/131 #1171，归一化 sha 与空体基线**逐字节同一** |

⇒ **必填集 = 单键 `{transactionId}`**。

补充规律：
- `{transactionId:""}` 与 `{transactionId:null}` 退回归一化 #1171 ⇒ 只有非空字符串才算有效提交。
- 未知键 `zzzNotAField:{}` / `zzzAnother:1` 全部 #1171 同构 ⇒ 无假阳性。
- 该后端**不裸回显 Jackson 类名**（统一包装成 #766），所以 kb#759 的 "Can not deserialize ... Class<...>" 判据在此世代无效，只能用「错误码前移」判据。

## 三、身份不由请求供给

零凭据 + 真实 txid → 400/98 **#411 customer_id_required**。
body `{customer_id:358700291}` / `{customer_id:"358700291"}` / `?customer_id=` / `?customerId=` / header `customer_id:` / `customerId:` —— **六通道投值全部仍 #411 同构**。

⇒ 该 handler 的会员身份只来自会话，客户端不可指定；跨主体派奖候选不成立。

## 四、带会话后可到业务层（二态分叉，证明 txid 真被查库）

自有 D 会话（cid=358700291）：
```
{transactionId:"TI2611101TKXH91NX0P"}   （该主体真实 CASH_VOUCHER 券） → 400/119 #669 invalid_ticket_type
{transactionId:"TI0000000000000000"}    （杜撰）                      → 400/121 #1070 ticket_claim_not_exists
```
长度 119 vs 121、错误码稳定二态 ⇒ transactionId 进入服务端查库并被真实消费；#1070 是"查无此券"的兜底文案。

⇒ 该端点是一个**会话内的"票券存在性 + 票券类型"oracle**（#1070=不存在 / #669=存在但类型不符）。价值极低：txid 是 18 位随机串不可枚举，且零凭据形态被 #411 挡住。

## 五、为什么没打通派奖（数据缺口，不是权限缺口）

`MCSFE_getAvailablePromotions` 的 `ticketDetails` 全类型计数：
CASH_VOUCHER=1，**FREE_SPIN=0**，RAFFLE/GOLDEN_EGG/PRIZE_WHEEL/GIFT_CODE/TEMU/DEPOSIT_DISCOUNT/SLOT_MACHINE/RED_PACKET_RAIN 全 0。

`claimFreeSpinTicketV2` 只吃 FREE_SPIN 类票券，而本租户自有主体名下**没有任何 FREE_SPIN 对象**可投 ⇒ 卡在数据前提而非契约/权限。
跨租户维此前已判「奖励类型是本租户子集」，同样无对象。

四通道 delta 全零：balance typeId=0/2 前后同 sha `16bf82f88651e289`、`getTicketHistories` 200/36B `{"list":[]}`、票券 `status` 仍 `AVAILABLE`、条件 `depositRequired 0/600` 与 `minTurnoverRequired 0/3000` 全未变。

## 六、复用口径

1. 先打 canonical 拿 #385 基线，再打尾斜杠——**看 `x-module-id` 是否消失**判定是否过闸。
2. 候选键投 `{}`，**看错误码是否从 #1171 前移**（而不是找类名）。
3. 拿到必填键后，先用"杜撰值 vs 真实值"两态判该字段是否真被查库（长度/错误码分叉），再谈业务利用。
4. 若目标最终报 `#669 invalid_ticket_type` / `#1377` / `#1029` 这类**业务语义闸**，说明契约已通、缺的是**奖赏对象**——此时应转去找"哪个类型有 count>0"，而不是继续磨 DTO。