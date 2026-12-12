# bitcasino.io 口令重置 token 结构泄露：末 10 位明文 = 过期 epoch（签发+86400s）

## 一句话
口令重置 token = 40hex 随机前缀（160bit CSPRNG）+ 10 位明文 Unix 过期时间戳（签发时刻+86400s）。
token 末 10 位直接泄露该账号口令重置窗口的精确终点。前缀不可预测 → **不构成账号接管**，
属时间元数据泄露（low）。与邮箱枚举类 finding（15822）不同：本条是 token 结构缺陷，非存在性差分。

## 前置条件
- 一个自己可控的收件邮箱（复现用 mail.tm 一次性信箱，仅作收信工具）。
- 能访问 bitcasino.io/graphql 的 h2c 旁路信道：普通请求会吃 CF managed challenge，
  必须 `--http1.1 --noproxy '*' -H 'Connection: Upgrade' -H 'Upgrade: h2c'` + Chrome UA。
- 无需任何登录态：相关 mutation 均匿名可调。

## 复现
### 1) 触发重置邮件（POST https://bitcasino.io/graphql）
```bash
curl --http1.1 --noproxy '*' \
  -H 'Connection: Upgrade' -H 'Upgrade: h2c' \
  -H 'Content-Type: application/json' \
  -H 'User-Agent: Mozilla/5.0 ... Chrome/131' \
  --data '{"query":"mutation RequestPasswordResetMutation($email:String!,$language:language,$domain:String!,$site:String!){userManagementRequestPasswordReset(input:{site:$site,email:$email,language:$language,linkDomain:$domain}){success errors{message params{value}}}}","variables":{"email":"<自控邮箱>","language":"en","domain":"bitcasino.io","site":"bitcasino"}}' \
  https://bitcasino.io/graphql
```
→ `200 / Content-Length 78`
`{"data":{"userManagementRequestPasswordReset":{"success":true,"errors":null}}}`
`Server-Timing: UserManagement;dur=28.104`

判据要点：
- 该形态（200+78B success:true + Server-Timing UserManagement 段）= name 真实存在且 resolver 执行；
  对照 500/2B{}（sha 44136fa355b3678a）是「input 含未知字段」的掩码响应，可用来确认判据灵敏度。
- 发信面不校验邮箱格式、无存在性差分（success:true 不代表邮箱真实存在）。

### 2) 收信取 token（mail.tm）
```
GET https://api.mail.tm/messages?page=1
Authorization: Bearer <自控信箱 token>
→ 命中 subject="Reset password" from=cs@bitcasino.io createdAt=2026-11-09T01:35:17+00:00

GET https://api.mail.tm/messages/<id>
Authorization: Bearer <自控信箱 token>
→ 正文链接 https://bitcasino.io/forgot-password/reset/<token50>
```

### 3) token 结构判定（零发包，python3 离线）
规则：`len(token)==50`；全 `[0-9a-f]`；`token[:40]`=随机前缀（20 字节）；`token[40:]`（10 位十进制）= 过期 epoch。
判定式：`int(token[40:]) - 86400 == 邮件 createdAt`（逐秒一致）。

8/8 真实样本全中（跨 2 个自造账号 + 本轮 1 枚活体），最大偏差 1s。完整可读样本：
```
040079756d5645c7e0ae228ea1ab227eda5930291794226317   → 1794226317-86400 = 2026-11-08T11:59:12Z == createdAt
60330e70e045d2b1a8a5075d9660b873741d573b1794226602
234d6c9f7fa4c759b4d0dd37270602e51b3a11d11794226452
883245e822da54de832d60d73990f4cd6501a33a1794226543
de1ca34e400ff8117a598000556f6cbb05c13e401794226608
d006e6a481402096f75caf50567daf86bdab2d001794226614
```
（另 2 枚样本含平台脱敏占位符，此处略；本轮活体样本 1794274517−86400 = 2026-11-09T01:35:17Z == 邮件 createdAt）
相邻样本 tail 差值 765/135/91/59/6/6/47903s 与真实投递间隔完全吻合（线性序列性不存在）。

### 4) 前缀不可预测判定（接管前提证否）
- 2688 次派生尝试（16 种拼接模板 × {md5,sha1,sha256,sha512,sha3_256,blake2b,blake2s} × ts±1 × 8 样本，
  种子含 email / profileId / userId 及其组合）→ 命中 0；
- 字节熵 6.77 bits/byte、16/16 nibble 均衡、8 枚前缀零重复（无重复前缀 ⇒ 非计数器/非时间派生）
⇒ 40hex 前缀为 160bit CSPRNG，无法由公开信息预测或推算。

## 这条信息有什么用
- 泄露任意目标账号口令重置链接的**精确有效窗口**（签发+24h）：
  可判断「该用户最近是否申请过重置、窗口何时关闭」，为社工/竞速类后续动作提供时间元数据。
- 结构缺陷本身提示 token 未签名未加密（明文承载过期时间）——若上游实现变化把前缀换成可派生量，
  即升级为接管面；遇到同族站可先拆一枚 token 看结构再定打法。

## 失败时的常见原因
| 现象 | 原因 |
|---|---|
| 响应 500/2B{} | input 里混入未知字段（如探测用 zzzBogusFieldQq）→ GraphQL 整体掩码；去掉多余字段 |
| 普通请求拿不到 200 | 吃了 CF managed challenge；必须走 h2c 旁路头族（--http1.1 + Connection/Upgrade: h2c） |
| 收不到邮件 | 邮箱域名被拦/进垃圾箱；换 mail.tm 再试；success:true ≠ 真实投递 |
| 末 10 位 − 86400 ≠ createdAt | 版本变更（有效期不再是 86400s 或结构变更）→ 触发证伪条件复核，勿硬套 |
| 前缀命中某派生模板 | 结构已变化，需重估是否升级为接管面 |

## 修复建议（写报告用）
1. token 改为「随机值 + 服务端存储过期时间」或带 HMAC 的自包含结构，勿明文拼接 epoch。
2. 重置链接里不要携带任何可解读的时间字段。

## 证据落盘
原始报文：r27529_01.hdr/.body、r27529_02.hdr/.body、reset_mails.json、inboxV.json（ARTEX 执行机，/root/artex/data/tasks/127/i27529/，2026-11-08 至 2026-11-09）。