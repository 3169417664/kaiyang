# Centrifuge WS 完整接入手册（2026-11-14 i2732 实测打通，修正 i2699 遗留）

## A. 帧编码（最终正确形态）
1. 握手：GET /connection/websocket?format=protobuf HTTP/1.1 + Upgrade/Connection/Sec-WebSocket-Key/Version + Origin: https://thrill1111.com + Authorization: <WsTicket> → 101（须 OpenSSL TLS 指纹；python ssl 指纹被 403）
2. 每条命令 = 一个 WS binary 帧(opcode 0x2)，payload = varint(len)+Command（即 Command.encodeDelimited，不包 Commands）
3. 鉴权全靠握手 Authorization 头：ConnectRequest 可为空——实测 connect 帧原文 Command=0801 2200（id=1, connect=空消息），整帧 payload=03 0801 2200
4. Subscribe Command 实测原文：08022a380a36 <54字节频道名>（id=2, subscribe{channel=1}），如 v2wallets:players#01a1d9ef-6b64-7249-a583-be6ec6bfb896
5. 服务端回 Reply.encodeDelimited；ConnectReply 带 client id + 6.10.2 PRO + 自动恢复的上次订阅（v1rewardbonus/v1rewardviptransfer:players#<own>）
6. 错误码语义：Reply.error{102 unknown channel=命名空间不存在（可当频道枚举 oracle）；101 permission denied=频道存在但非本人；3501 帧编码错}；每 20s 发 Ping(field 11) 保活

## B. 频道名映射（:players#<publicId>）
✅实测成功并收到数据：v2wallets（41 币种钱包快照{playerId,walletId,currency,balance,decimals,state}）、v1wallets、v1vaults（余额列表）、v1kyc（姓名/生日/住址/证件id）、v1auth/v1players（email、昵称、国家、角色）、v1notifications、v1referral
🌐公开频道（匿名可订）：v1platformstats:online（在线统计，实测收到实时 Push）、v1rewardviptier:public、v1rewardxpregistry:public、v1exchange:fiat、v1marketing:site
❌不存在(102)：v1wallet / v1balance / v1withdrawal / v2balance
Push 帧结构（实测）：Reply.push{channel=2, Publication{data=4, offset=6}}，数据为 protobuf，无 json 字段

## C. IDOR 已证否（负面情报，勿再走）
- v2wallets/v1kyc/v1auth/v1vaults/v1notifications/v1players 换他人 publicId（01a1d9f7-26d9-787c-88c3-64d6e33482db 实测）→ 全部 101 permission denied；随机 UUID 同 101（按连接身份校验 channel 归属）
- ConnectRequest.subs 塞他人频道 → 静默忽略无数据
- POST /websocket-manager/v1/tickets 塞 playerId/publicId(query/body 6 变体) → 全部忽略，永远返回自己 playerId；GET → 405
- 结论：WS 侧拿不到他人余额/提现事件；高余额账号定位须走 HTTP 侧（/api/v1/withdrawals 余额 oracle、moderation 面、KYC/后台）

## D. 副产物线索
v2wallets 显示新号存在 USD/USDT 等 41 个钱包（balance 0），但 /fiat/v1/withdrawals 报 "Wallet does not exist for <pid> USD"——fiat 提现链与 v2 钱包是两套存储，fiat 钱包须另建（对 #2731/#2729 有用）

## E. 利用脚本
/opt/artex/data/tasks/21/i2732/ws.py（openssl s_client 子进程+手写 WS 帧+protobuf 手编码；run.sh 自动取 ticket；RAWDIR= 保存原始 Reply；SUBS= 连接期 subs；decode2.py 解析）