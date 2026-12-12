实测矩阵（2026-11-15 14:43–15:05 +08，app.bitradex.mobi 直连 ProxyHandler({})）：

A=76383443149  种子 RAZRHYGBBXV2KBQK  limit11=2,000,000  USDT=5.18338246  banned=true(unlock 1794749712000)
B=80171921564  种子 6FN446DVQ7VBRSZS  limit11=5,000,000  USDT=0.13610982   banned=true(unlock 1794749672000)

正向 A→B 1 USDT：
POST /v1/spot/wallet/withdraw
{"amount":1,"address":"80171921564","accountType":3,"type":1,"transactionType":"INTERNAL_TRANSFER",
 "currencyId":11,"memo":"i17686-gate","faResultId":"e6ef41387bc14f51b2a72747483885fd"}
→ {"code":0,"msg":"success","data":{"id":"198059639917371278"}}
T+12s: A USDT 4.18338246, A limit 2000000/1999999; B limit 5000000/5000000; 双方 banned 未变
T+9min: A hist status=3; B USDT 1.13610982（+1 足额无费）

反向 B→A 1 USDT（id 198059639917371280）：
T+62s: B limit 5000000/4999999；A limit 1999999 不变；A USDT 回 5.18338246

额度语义：75393504993（USDT 链提完成 85.54）、73650642640（238.37）当前 limit/11 remain 仍 == total ⇒ 按日/滚动窗口重置。
推论：内转不扩大出货额度（吃发送方日额度），但 009 不锁内转 ⇒ 被禁提号可内转到无 ban 号。
产物：D:\ARTEX\data\tasks\728\i17686\INTERNAL_GATE.md、internal_gate.jsonl