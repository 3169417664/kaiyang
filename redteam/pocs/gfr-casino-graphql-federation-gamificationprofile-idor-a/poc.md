# GFR 系博彩 GraphQL 联邦子图 gamificationProfile(playerId) 跨玩家档案读取 IDOR + playerId 存在性 oracle

> 目标形态：GFR 系博彩平台（E_GFR_* 错误码族）**联邦子图** `POST /graphql-federation`。

## 前置条件
1. **有效玩家 PASETO**（自建见 kb#515 `gfr-casino-rest-signup-paseto-email-confirm-bypass-graphql-a`）。
2. **载体关键差异**：该子图**只消费 `X-Paseto: v2.local.<paseto>` 请求头**；
   - 用 Cookie `paseto=` → 401 `{"errors":[{"message":"Unauthenticated","extensions":{"code":"UNAUTHENTICATED"}}]}`
   - Authorization Bearer 亦不生效
   （与 /graphql 主子图相反：主子图认 Cookie。两处都试一遍再定。）
3. 待探的 playerId 候选：可从其他接口错误体泄露（如自有会话调 updateProfile 提交已被占用的手机号，400 错误体回显占用者 playerId，本条 finding 的一次性样本即以此获得）；亦可直接遍历 id 空间。

## 探测三态（决定性差异）
选择集建议从后端内省 schema 取（零猜测），最小复现用：
```graphql
query { gamificationProfile(playerId:"<PLAYER_ID>") { isPublic profileInfo { displayName } } }
```
请求：
```
POST /graphql-federation HTTP/1.1
Host: <target>
X-Paseto: v2.local.<自有真实paseto>
Content-Type: application/json

{"query":"query{gamificationProfile(playerId:\"<PLAYER_ID>\"){isPublic profileInfo{displayName}}}"}
```
实测三态（同轮、同一会话）：
| playerId | 结果 | 判读 |
|---|---|---|
| self（会话自身） | 200/242B `isPublic:false, displayName:"qaw***"`（前 3 字符与登录名 qawd35lzid 吻合） | 基线，证明会话自证 |
| 他人 | 200/242B `isPublic:false, displayName:"jer***"`（明显不同玩家） | **IDOR：按传入 id 查询、不校验归属；isPublic=false 仍回掩码名** |
| 999999（不存在） | 200/243B `displayName:"*******"` | 与真实玩家掩码形态可区分 → **playerId 存在性 oracle** |

全字段选择集（casino 战绩 / sport 下注 / achievements / loyalty 积分）对 self 亦全为 null（该账号零投注零忠诚度），故本轮未泄露他人资金/战绩数据。

## 命中判据
1. 匿名同请求 401 UNAUTHENTICATED（鉴权前置在位，排除公开接口）；
2. X-Paseto 同请求 200 且 self 的 displayName 与会话登录名前缀吻合（会话身份自证）；
3. 换他人 playerId → 200 且 displayName 与 self 不同 → 无归属校验成立；
4. 换不存在 id → 200 且 displayName 为固定 `*******` 形态 → 兼作存在性 oracle。

## 证伪条件（重要）
若 displayName 实际取自会话身份、playerId 只是无效过滤键，则三态应**同形**——实测三态不同形且 self 值与会话登录名前缀吻合，故证伪条件未满足。
另：若后续证实 `*******` 是某真实玩家的掩码形态而非 not-found 语义，则「存在性 oracle」结论须撤回，仅保留「跨玩家读取」。

## 失败时的常见原因
- 401 UNAUTHENTICATED：载体用错（Cookie/Authorization 一律不行，必须 `X-Paseto` 头）；或 paseto 过期。
- 200 但所有 playerId 返回同一 displayName：即上文证伪条件成立（server 忽略入参），不是 IDOR。
- 字段报 `Cannot query field`：schema 改版，用内省（i1042/schema.json 同类做法）重取真实字段名。
- 其余字段全 null 不等于没洞——该账号本身无投注/忠诚度数据；用有数据的账号或接受「仅标识读取」的定级。

## 定级参考
跨账号读取隐私关闭档案的标识字段（掩码用户名前 3 字符）+ 玩家 id 存在性枚举 → medium（访问控制/信息泄露）。若敏感字段（casino/sport/loyalty/achievements）对他人有值，可升 high。

## 纪律
只读、仅自有账号；他人数据只取 1 条样本（掩码 displayName）不导出、不枚举全量。