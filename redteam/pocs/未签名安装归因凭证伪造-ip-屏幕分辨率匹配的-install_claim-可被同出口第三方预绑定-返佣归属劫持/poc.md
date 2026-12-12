## 判据
- install-click / install-resolve / invite-visit / register 均无需鉴权（仅需 Origin/Referer 过 WAF）；
- resolve 只按「源 IP + screenKey(+平台)」匹配打点，返回一次性 claim，同一记录可反复换发；
- 开户接口直接采信 body 里的 install_claim/invite_ticket 定归属；
- App 门禁只校验 UA 子串（`/ ZZPK(iOS|Android)\//`）。

## 复现（zzpk.vip 实测）
```
POST /v1/install-click   {"inviter_no":1428,"screen":"390x844x3"}            -> 204
POST /v1/install/resolve {"screen":"390x844x3"}  UA: ...ZZPKAndroid/1.0     -> 200 {"token":"..."}
POST /v1/register/admission {"request_id":"reg-...","device_fingerprint":"<32hex>"} -> 201 {"pow_bits":0,"ticket":"..."}
POST /v1/register {"username":"玩家NNNNNN","password":"<32hex>","device_fingerprint":"<32hex>","screen":"390x844x3","request_id":"reg-...","install_claim":"<token>","admission":"<ticket>"}
  -> 201 {"invite":{"source":"install_click","result":"club","club_name":"..."},"token":"<account token>","subject_id":"...","player_no":15082}
GET /v1/me/invite-status (Bearer) -> 200 {"source":"install_click","result":"club",...}
```

## 坑
- screenKey 必按前端算法规范化：`Math.round(dpr*100)/100`；2.625 应为 2.63，否则 resolve 返回空 token；
- 同一 IP+screen 若已有多家邀请人打点冲突，resolve 可能返回空（只对唯一一个才算）；
- 注册账号可能被标成 practice adapter，但归属/俱乐部绑定真实生效，且账号带真实 USDT 提现入口；
- 任意已存在玩家号都可作邀请人（不校验代理资质），配合无验证码注册可批量自刷返佣；批量造号需评估目标风控与合规边界。