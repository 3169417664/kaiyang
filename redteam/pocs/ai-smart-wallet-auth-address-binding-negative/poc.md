# ai-smart.io Token↔Address 绑定验证（阴性，含 2026-11-10 修正）

> ⚠️ 修正：本条目早期结论「业务参数里的 address 被完全忽略、无 IDOR」**已被证否**。
> `getNftTotalUsdtReward` 不校验 params 地址归属，可读任意地址数据（finding#372，kb id 913）。
> 现结论：**头部 Token↔Address 绑定成立；params 地址归属需逐方法验证。**

## 入口与协议
- 真实业务 API：`https://sat.ai-smart.io/pledge/rpc/api`（tokenV1）、`https://sat-stake.ai-smart.io/pledge/rpc/api`（tokenV2）、`https://dev1.ai-smart.io/pledge/rpc/api`（同构部署）
- 主站 `https://ai-smart.io/api` 与 `/pledge/rpc/api` 是 Next.js 404，不是业务 API
- 登录：JSON-RPC `method=getAddressToken`, `params=[address, signature, exp]`
  - message = `"Sign this message to login SAIT." + exp`（EIP-191 personal_sign）
  - exp = 当前秒 + 120（秒级时间戳）
- 会话头：`Token: <JWT>` + `Address: <0x...>`，两者都必需（缺 Address→auth internal error；缺 Token→token invalid or expired）

## 验证结论（均为实测）

### A. 头部绑定（阴性，仍然成立）
1. 自建任意以太坊密钥对可正常换取 JWT（无白名单）；错误签名/随机签名→`signature information does not match`，空签名→`signature cannot be null`，exp 过期→`expire error.`
2. JWT 为 HS256，claims={address,signature,exp,iat}，服务端有 redis 台账；alg=none→`token not found in redis`，篡改 payload→`token invalid or expired`
3. 服务端强校验 Address 头 == token 的 address 声明：不一致统一 `address does not match token`（getRecommendRelation/getTeamNum/getTeamNumDirect/getMembersTeam/getDynamicRewardHistory/getBalanceOf 一致）
4. 绕过穷尽：Address 大小写/前后空格会被归一化（无缺陷）；HTTP/1.1、HTTP/2 重复 Address 头取第一个（仍须匹配 token）；`"A1, A2"` 拼接被拒；sat 的 token 在 sat-stake/dev1 使用、反之亦然全部 `token invalid or expired`（三套独立 token store）
5. 副作用观察：getRecommendRelation/getBalanceOf 等会为任意地址自动建号（id 递增），30+ 请求未见限流——可批量造号，但无直接数据外泄

### B. 参数级归属（修正：不是全阴性）
- 常规只读方法（getRecommendRelation / getTeamNum / getTeamNumDirect / getMembersTeam / getDynamicRewardHistory / getBalanceOf）：
  token A1 + Address A1 + params A2 → 返回的仍是 A1 记录，参数地址被忽略。
- **例外：`getNftTotalUsdtReward`（与 getLeaderAddress 的零鉴权问题不同，这里要求登录）**
  token A1 + Address A1 + params[第三方小写地址] → 返回该第三方地址的累计 NFT USDT 奖励；
  换成自己地址 → 0；同一地址大写混写 → 0（按地址串大小写敏感精确匹配）；
  去掉 Token → `-32001 token invalid or expired`；Address 头换第三方 → `-32001 address does not match token`。
  详见 kb id 913 / `ai-smart-sat-pledge-rpc-getnfttotalusdtreward-param-address`。

## 复用方式（已按修正改写）
想验证同类「钱包签名 + 自定义双头」站点时，分两层、逐方法验证：
1. 头部绑定：Token A1 + Address A2 → 统一 `address does not match token` 即头部绑定成立；
2. 参数级归属：保持 Token A1 + Address A1，把 params 里的地址换成 A2，**遍历方法列表**逐个试。
   只测 2~3 个方法就下「params 被忽略」的结论，会漏掉 getNftTotalUsdtReward 这类单方法缺口。