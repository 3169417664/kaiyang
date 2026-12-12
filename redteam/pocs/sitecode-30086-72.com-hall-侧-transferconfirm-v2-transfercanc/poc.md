# siteCode=30086：transferConfirm 族对 payKind=100 单不可达（阴性）

## 结论
- 本租户可自助建单的只有 **payKind=100 NOWallet 在线收银台**（30564 USDT / 60562 BTC，走第三方 hivgv 落地页）。
- 对这类真实落库单：
  - **status=1（等待支付）**：`transferConfirm`（蛇形 order_no）与 `transferConfirmV2`（驼峰 orderNo）无论本人还是他人调用，一律 `200 {"errorCode":41050,"code":0,"msg":"订单不存在"}`；补 `utrCode/utr`、`transferCertificate`、`channelId/payTypeId/payKind/amount/currency` 全字段亦同。
  - **status=3（订单超时）**：**本人**调用回 `{"msg":"您的订单已超时，请重新发起订单！"}`，**他人**调用回 `{"msg":"订单不存在"}` ⇒ 该叶的查单把 status=3 纳入、status=1 不纳入，且跨账号始终被归属校验挡住。
  - `transferCancel` / `transferCancelV2` 对本人 status=1 单与跨账号单均「订单不存在」，无单被取消。
- 读叶归属：他人 `orderInfo` / `orderInfoV2` / `refreshStatus` 对本人单均「订单不存在」，`orderListV4` 只回本人列表（空）⇒ 无 IDOR。
- 全程订单 `status/payedtime/notifyTime` 零位移、`accountTotal` 16 项全 0；订单上的 `giftAmount`（0.1 / 0.02）只是展示值，未进 balance/bonusReceive。

## 为什么不能复用 kb#13485 的 exploit
kb#13485 的「自有单零校验推进确认中」建立在 **payKind=200 转账存款** 订单（`offlineOrderV3` 建单，paymentid=2004/receive_id=90044）上。本租户 `payplatformlistV3(payKind=200)` 回 `paymentid=2004` 但 `list=null / payment_ids="" / channelIds=[]`，`offlineOrderV3` 用 2004+90044 或缺 receive_id 均 `41050「支付方式错误」`（见 kb: sitecode-30086-72.com-usdt-白标-无-paykind-200-转账存款通道…）⇒ 该载体在本租户不存在。

## 复测条件（出现以下任一条才值得重派）
1. 本租户开通 payKind=200 并下发真实 `receive_id`；
2. 出现其他能把订单初始状态建成非 status=1（如 status=2）的建单叶；
3. `depositPay` 的密文契约被还原（当前用合法 finance 信封仍报 `41050 last block incomplete in decryption`，说明它用另一套密钥/信封）。

## 复测脚本口径
`/opt/artex/data/tasks/1/i28214/lib.py`（A=826240943 / B=701425346，k2=md5(SK+uid)[:16]、IV=5421698523412578、直连 trust_env=False、串行≥3s；`paysubmit`/`hall` 两个函数可直接复用）。