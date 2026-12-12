## 结论
siteCode=30086 的 /hall/api/finance/pay/payKind=200（转账存款）通道未配置收款账户，会员侧无法建转账存款单，transferConfirm/V2 凭证链在该租户不可达。

## 实测（2026-11-19，自有会员 uid 826240943，SK 09b97e7a…6194）
- 头：siteCode:30086 / currency:USDT / platformType:5 / x-version:9 / domain:72vip1.com / token / x-object-id:{"uid":"826240943"}；trust_env=False 直连；响应体为 AES(KEYM=md5(SK+uid)[:16]) 密文，错误包为明文。
- payplatformlistV3（明文，crypto:enable=false）{"payplatformid":210083,"payCurrency":"USDT","payKind":200}
  → {"code":1,...data:{type:2,name:"转账",content:"虚拟币",payline_type:2,paymentid:2004,payment_name:"虚拟币",...,"list":null,"channelIds":[]}}
  → payplatformid=2004 / 去 payCurrency / payType=2 / 空 currency 均回 41050「无法获取充值通道」
- offlineOrderV3（密文）{"paymentid":2004,"receive_id":90044,"money":"5","payCurrency":"USDT",...} → {"errorCode":41050,"code":0,"msg":"支付方式错误"}；省略 receive_id 同回。
- payplatformlistV4（密文同体）→ 41050「无法获取充值通道」；payInfos → data:null。
- 对照（该租户实际在用的通道）：NOPayList → payKind=100 的 NO钱包通道（channelId 30564 TRC20 min10 / 30562 ERC20 min20，merchCode usdtnowalletpay，url https://axaimx.xmiax.top/pay/paysubmit/30086）。

## 用法/判据
打任意 WG-lobby 白标租户前，先 payplatformlistV3(payKind=200) 看 list 是否非空：
- list[0].id 存在 → 按 KB 13485 走 offlineOrderV3→transferConfirm(V2)。
- list=null / payment_ids="" / channelIds=[] → 该租户无转账存款通道，别再浪费 offlineOrderV3 请求（一定 41050 支付方式错误）。

## 附带
会员侧审核类写叶（certify/auditTaskPageListV2、pinAuditTask、pay/depositPay）在自有 SK 下均只回本人数据或 41050 解析包异常，未发现「会员可把存款单置为已支付/加余额」的 BFLA 写叶；余额 16 项恒 0。