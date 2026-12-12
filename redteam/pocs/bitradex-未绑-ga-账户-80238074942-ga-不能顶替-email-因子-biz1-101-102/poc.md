# 实测：GA 不能顶替 EMAIL 因子（未绑 GA 账户）

环境：app.bitradex.mobi 直连，ProxyHandler({}) / curl --noproxy '*'，1r/s，802 自身 token，头含 check_agent: app_traffic + device: app + client-lang: en，不带 user-id/account-id。

## faItems 原文
```
biz1  : [{"msgType":"USER_2013","validateItemType":0,"priority":1}]
biz101: [{"msgType":"WALLET_2002","validateItemType":0,"priority":1}]
biz102: [{"msgType":"WALLET_2001","validateItemType":0,"priority":1}]
biz104: [{"msgType":"WALLET_2004","validateItemType":0,"priority":1}]
biz202: [{"msgType":"STAKE_INNER_TRANSFER","validateItemType":0,"priority":1}]
biz139: [{"validateItemType":2},{"msgType":"WALLET_2002","validateItemType":0}]   # 若已绑 GA 的形态：GA+EMAIL 并列
biz5/61: []   # 零验证
biz31 : 1505 You have reached the timeout limit, please retry after 24 hours
```
validateItemType:0 = EMAIL，2 = GA。

## 回码矩阵
| 请求 | 回码 |
|---|---|
| getFaResult biz1&googleCode=<TOTP>（无 emailCode） | 1304 Email verification code cannot be empty |
| getFaResult biz1&emailCode=&googleCode=<TOTP> | 1304 |
| getFaResult biz1&emailCode=000000&googleCode=<TOTP> | 1307 Email verification code error |
| getFaResult biz139&googleCode=<TOTP off 0/-1/+1> | 1304 ×3 |
| getFaResult biz101/102/104/202&googleCode=<TOTP> | 全 1304 |
| bindGoogleAuth(fid 来自 biz5/biz61) | 1312 Current operation credential cannot operate current process |
| PUT /v1/user/fa {faResultId:fid(biz5),type:GA} | 1312 |
| bindGoogleAuth {faResultId:<biz1 的 faCheckId>} | 1302 Current operation has timed out |
| bindGoogleAuth {faResultId:""} | 405 faResultId 不可为空 |
| getFaResult checkId(biz1)&faBizType=5 | 1502 Verification business type error |

## 复用要点
1. 判定账户能否零验证重绑 GA，只看 biz1 的 faItems 是否 `[]`；非空（USER_2013）就不要再试 bind 分支，直接去找邮箱码。
2. getFaResult 的因子校验顺序是 email 在前——只给 googleCode 永远不会被消费，1304 不代表 GA 码错。
3. 想预判「绑 GA 后资金 biz 形态」看 biz139：type2(GA)+type0(EMAIL) 并列，说明 GA 是新增因子而不是替换 EMAIL。
4. biz31 有 24h 超时次数上限（1505），不要反复刷。
5. 复核工具：curl.exe --noproxy '*' 与 python urllib ProxyHandler({}) 结果一致，可互证。