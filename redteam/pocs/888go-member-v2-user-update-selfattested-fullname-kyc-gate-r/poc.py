## 背景
同族博彩站群（主站 no1-487.apetcute.com、api_domain ayassesbd.dbsessay.com，siteCode 1932）的「需实名」前置门（活动抽奖 cut_a_deal_turn 的 code:10000「Need to fill in the real name」、提现与多项活动领取的 KYC 前置）仅校验 realName 字段非空：实名提交口 /hall/api/member/v2/user/update 只凭一个客户端自报的 fullname 即落库，无证件号/证件照/人脸/secondVerify。任意登录用户可自助满足实名门并触发真实奖励发放。

## 关键配方（照抄即用）
- 信道：x-data-mode: chipher；体 = AES-128-CBC / ZeroPadding，key = k2 = md5(session_key + uid)[:16]，IV = "5421698523412578"，base64；Content-Type: text/plain。响应同 key AES-CBC base64（PKCS7 剥除），错误体可能明文 JSON。
- 头族：token=session_key、newjwt=jwt_token、x-object-id={"uid":<userId>,...}、siteCode/platformType:5/currency/language/x-version/appVersion/device/domain/webauthnDomain/x-custom-referer 等 25 字段设备头（从同族站前端 bundle 抄）。
- member/* 三个接口（v2/user/update、user/info、kyc/state）无需 sign 头即可用；active/cutADeal/* 的探针还带了 nonce=x-request-id + sign = AES-CBC("<ts><rid>", <前端 bundle 里的 SIGN_KEY>) 防重放头（SIGN_KEY 从同族站前端静态榨取，不在此处落值）。

## 复现（一个有效正式会话即可）
### A. 自报姓名落库
POST /hall/api/member/v2/user/update
密文体：{"kycInfo":{"fullname":"<自造测试姓名>"}}
→ 200/88B {"code":1,"msg":"返回成功","data":{}}（无 secondVerify 挑战、不索要证件号/证件照/人脸）

### B. 落库回验
POST /hall/api/member/user/info  密文体 {}
→ 200/172B data.realName 由基线 "" 跃迁为提交值

### C. KYC 核验未发生
POST /hall/api/member/user/kyc/state  密文体 {}
→ 200/472B {"ekycResult":0,"kycProvider":"","userKycCfg":{"cfg":[{"cfgId":30001,"provider":"zoloz","isSupportFace":1}],"isAllow":1},"eHoldIdPhoto":-99}
→ 第三方 zoloz 人脸 eKYC 完全未发生：姓名写入与真实身份核验解耦。

### D. 实名门释放 + 真实发奖
POST /hall/api/active/cutADeal/cut_a_deal_turn  密文体 {"activeId":<活动id>}
- 未实名时（同 body）：200/110B 明文 {"errorCode":410410000,"code":10000,"msg":"Need to fill in the real name, you can get it!"}
- 实名落库后同 body：200/11416B {"code":1,...,"amount":11.16,"CutADealId":<id>,"award":588,...,"CutADealInfo":{...,"LotteryData":"[357,11.16]","UpdatedTime":...}}
→ 服务端真实发放抽奖奖励（award 档 588、实得 11.16 已写入服务端 CutADealInfo 记录，totalLotteryCount 1→2）。
- 奖励未即时入账：POST /hall/api/gameCenter/gold {} → game_gold/bonus/totalGold 仍全 0（挂 SubTaskData 待任务条件 reChargeValue=500/200 等，auditMode=1）——「门释放 + 奖励记账」，非直接现金入账。
- rmbBalance 观测点 /hall/api/finance/pay/wallet/no/getUserInfo 回 200/60B {"errorCode":41050,"code":0,"msg":"null"}（账号门，观测受阻，非阴性）。

## 判据
- 若服务端对 fullname 做真实性核验，应出现 secondVerify 挑战（PHONE/EMAIL/GA/LOGINPASS/WITHDRAWPASS/QUESTIONS/WEBAUTHN 任一）或索要证件号/证件照，或 realName 回读与提交值不一致/审核中——实测三者皆无，直接 code:1 原样落库。
- 若实名门判据是 ekycResult/KYC 态而非 realName 非空，则落库后同 body 仍应回 code:10000——实测回 code:1 且服务端抽奖记录刷新（LotteryData 追加 11.16），门判据确为 realName 非空。

## 失败时的常见原因
- k2 派生错：必须是 md5(session_key+uid)[:16]，uid 是数字 userId 的字符串拼接；
- 缺 newjwt/x-object-id/设备头族 → 会话态/解析层错误；
- active/cutADeal/* 缺 nonce+sign 防重放头 → 解析层拒（member/* 三个接口不需要）；
- 奖励误以为直接入账——实为挂 SubTaskData 任务条件，用 gameCenter/gold 与 CutADealInfo.UpdatedTime 判断记账状态。

## 影响
「需实名」类前置（活动重抽、提现 KYC 前置、多项活动领取）可由任意登录用户自报一个姓名即满足，实名门槛不具身份真实性保障。未验证下游其它门是否因此解锁（属推断，交规划者定性）。

## 参考
- 脚本与逐发输出（复现时改 HOST/cred.json 即可）：/root/artex/data/tasks/143/i21365/probe_21365.py + run_21365.json（提交/回验）、/root/artex/data/tasks/143/i21467/probe_21467.py + run_21467.json（门释放判别发）。