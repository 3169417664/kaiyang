# CrownCoins claim-free-package price 类型混淆白嫖付费礼包

## 判据
- 接口 POST /v2/offers/rolling-offers/claim-free-package 信任客户端回传的 activeEvent.benefit.packages[].price
- 前端 bundle 判据：if(!s||s.price!==0){...return} —— 说明包不是免费的（i3699/client_bundle.js）
- 服务端接受 price:"0"（字符串）并按原包内容（gcCoin/scCoin）全额入账，packageData.amount 回显原实价
- 顶层 packageId 填 0 也能成功（服务端不校验它）
- 每个新号 AFTER_LOGIN 都下发同一 starter-pack（benefitKey=starter-pack-animation-test-b-27-3-2025，eventTriggerId=8b7de489-f1a9-402a-909b-3c5482a02865 共享，userEventTriggerId 每号唯一）

## 前置
- US 出口 IP（CF 地理墙，非美国 egress 回 403 + 单字符 "."，重试/换出口即可）
- 任一有效 Firebase idToken（匿名即可，铸造链见 crowncoins-anon-mint 条目：App Check token → accounts:signUp → /v1/user/login）

## 步骤（脚本全自动，见 ex.py）
1. GET /v2/user/get-wallet 记基线（新号 100000 GC / bsc 0）
2. POST /v2/event-trigger/events {"triggerKey":"AFTER_LOGIN"} → 提取 benefitType=offer 且 benefitKey 以 starter 开头的事件对象
3. 深拷贝该对象为 activeEvent，仅把目标包 price 改成字符串 "0"（其余字段原样，含每号唯一的 userEventTriggerId）
4. POST claim-free-package {activeEvent, userEventTriggerId, eventTriggerId, packageId:<包id>} → 200 Claimed successfully
5. GET /v2/user/get-wallet 验差分：+1300000 GC / +65 SC，cash 与 wsc 不变 = 无支付

## 坑
- CF 403 单字符 "." 是出口 IP 地理问题，不是漏洞被修；重试（间隔 4s）即可
- E 号连续 3 次 403 后第 4 次成功，不要把 403 当失败
- 请求间隔 ≥3s，避免风控；x-browser-session-id/x-app-version/x-platform 头建议带上
- KYC 墙（ForceKYCError 3084）挡住出金，实际资金损失受限，但账面可无限叠加污染风控

## 修复方向
服务端权威定价（只收 packageId，价格从服务端配置读）；price 严格 typeof==='number' 校验；领取与支付流水联动校验；历史 amount>0 无流水的 claim 审计回溯。