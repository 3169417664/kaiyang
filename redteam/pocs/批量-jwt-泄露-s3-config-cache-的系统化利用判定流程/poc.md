# 批量 JWT 泄露（config-cache 类 JSON）利用判定流程

适用：S3 兼容桶匿名可读的 JSON 缓存/配置文件中含 tokens 字段（HS256 JWT 数组或 dict）。

1) 全量解析（python3，勿抽样）：`base64.urlsafe_b64decode(payload.split('.')[1]+'==')`，汇总用户名/角色/id 分布/iat/exp。注意区分：带 id 的服务账号 vs 不带 id 的真实运营者（后者更有爆破/接管价值）。
2) 传输方式矩阵回放（同一查询如 {currentUser{username}}）：Authorization: Bearer / Authorization 裸值 / Cookie: token,jwt,auth / x-token / token / access_token / x-access-token / Bearer+X-Requested-With。全部 null 才能下"不被接受"结论。
3) HS256 离线爆破（零目标流量）：`hmac.new(secret, f"{h}.{p}".encode(), sha256)` 与签名比对；候选=常见 JWT secret（keyboard cat/jwt_secret/shhhhh/...）+ 目标词（域名/公司/泄露的用户名/内部代号）× 年份/符号/_secret 变体。命中即可伪造任意 admin token。
4) 若目标 GraphQL 有 getToken(username,expiresDays) 且不需密码 → 这是最高价值铸造接口，但通常被字段级鉴权拦（lib/directive.js FORBIDDEN）。registerUser 同理。
5) login 定向试探：只用泄露的真实运营者用户名 × 3-4 个高概率口令，3s 间隔；遇 "Too many login attempts" 全局限速立即停手。
6) 判定口径：token 被拒 + secret 未破 + 写权限证伪 = 泄露属实但"当前不可转化为入口"，落 fact 说明残留风险（一旦共享 secret 即全接管），勿硬打。