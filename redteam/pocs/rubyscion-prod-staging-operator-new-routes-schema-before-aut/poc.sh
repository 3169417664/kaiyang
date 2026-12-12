# Rubyscion/Scion 生产+staging：新 operator 写路由 schema 校验先于鉴权（含 portal 常量枚举）

## 结论先行
- 根因同族 F-11723/12216/11928：Fastify 路由把 JSON-schema 校验（body / querystring）放在鉴权与权限检查之前。
- 实例 1 `POST /platform-ops/site`：空 body → 400 `FST_ERR_VALIDATION`，依次点名 `name → domains → type`。
- 实例 2 `POST /site-ops/provider`：空 body → 400 点名 `name`，逐级回吐 `category → type → config → secrets`。
- 实例 3 `GET /shared/operator/site/list?portal=<非法值>` 与 `GET /shared/operator/permissions/actions/<非法值>`：400 报 `querystring/portal must be equal to constant` ×4，暴露合法 portal 恰好 4 个：`player-ops / site-ops / iam-ops / platform-ops`。
- 边界：按回吐字段补齐合法 body/合法 portal 后仍是 `403 {"message":"Invalid permissions","code":"403"}`，**权限墙未绕过**。severity=low，定性 improper-authorization-ordering / info-leak。
- 价值：拿到两条此前未锚定的 operator 写接口的半份请求 schema，以及 portal 全集，供精确构造后续 IDOR / 参数污染 / 权限边界测试。

## 前置条件
1. 一个任意自注册玩家账号（生产门户 play.<主域>；staging 门户 player-portal.staging.<后端域>）。
2. 站点头白名单：
   - 生产 `Site-Domain: play.peakplay.com`
   - staging `Site-Domain: player-portal.staging.rubyscion.tech`
   （用错环境的值会落到别的 vhost，返回 404/403）
3. 低权限玩家 Bearer sessionToken。
4. `curl --noproxy '*'` 直连，浏览器 UA，请求间隔 ≥1.2s。不要用真实玩家账号。

## 0) 取低权限玩家 Bearer（三步自助，详见同族条目 kb 862）
```bash
API=https://api.production.rubyscion.tech     # staging 换成 https://api.staging.rubyscion.tech
SD='play.peakplay.com'                        # staging 换成 player-portal.staging.rubyscion.tech
UA='Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'

# a. 取 Firebase web apiKey（确认 enabledProviders 含 email）
curl -s --noproxy '*' -A "$UA" -H "Site-Domain: $SD" \
  "$API/player/session/authconfig?userType=player"

# b. Firebase 自助注册拿 idToken
KEY='<FIREBASE_WEB_API_KEY>'
EMAIL="qa$(date +%s)$(openssl rand -hex 2)@example.com"
curl -s --noproxy '*' -A "$UA" -X POST \
  "https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=$KEY" \
  -H 'Content-Type: application/json' \
  -d "{\"email\":\"$EMAIL\",\"password\":\"Qa!Str0ng-Passw0rd\",\"returnSecureToken\":true}"

# c. 注册玩家 + 换玩家 sessionToken
curl -s --noproxy '*' -A "$UA" -X POST "$API/player/account/register" \
  -H "Site-Domain: $SD" -H 'Content-Type: application/json' \
  -d '{"authKey":"<idToken>","name":"QA Tester","attribution":{"raw":{"url":"https://'"$SD"'/","referrer":"","userAgent":"'"$UA"'"}}}'
curl -s --noproxy '*' -A "$UA" -X POST "$API/player/session/open" \
  -H "Site-Domain: $SD" -H 'Content-Type: application/json' \
  -d '{"authenticationMethod":"firebase","firebaseToken":"<idToken>","userType":"player","attribution":{"raw":{"url":"https://'"$SD"'/"}}}'
# → {"sessionToken":"eyJ..."}
```

## 1) 对照组：证明 token 有效
```bash
curl -s -i --noproxy '*' -A "$UA" -H "Site-Domain: $SD" \
  -H "Authorization: Bearer <sessionToken>" "$API/player/account"
# 期望 200，回显本人 id/name；否则 token 或站点头有问题，后面全部无效
```

## 2) 实例 1：POST /platform-ops/site —— 空 body 回吐必填字段
```bash
P=(-s -i --noproxy '*' -A "$UA" -H "Site-Domain: $SD"
   -H "Authorization: Bearer <sessionToken>" -H 'Content-Type: application/json')

curl "${P[@]}" -X POST "$API/platform-ops/site" -d '{}'
# 期望 400 {"message":"body must have required property 'name'","code":"FST_ERR_VALIDATION"}

curl "${P[@]}" -X POST "$API/platform-ops/site" -d '{"name":"x"}'
# 期望 400 点名 'domains'

curl "${P[@]}" -X POST "$API/platform-ops/site" \
  -d '{"name":"x","domains":["x.example"],"type":"sweeps"}'
# 期望 403 {"message":"Invalid permissions","code":"403"} —— schema 通过、权限墙生效
```

## 3) 实例 2：POST /site-ops/provider —— 链式回吐 5 层字段
```bash
curl "${P[@]}" -X POST "$API/site-ops/provider" -d '{}'
# 400 点名 'name'
# 逐级补齐：name → category → type → config → secrets
curl "${P[@]}" -X POST "$API/site-ops/provider" \
  -d '{"name":"x","category":"AUTHENTICATION","type":"API_KEY","config":{"minLength":1},"secrets":{}}'
# 期望 403 {"message":"Invalid permissions","code":"403"}
```

## 4) 实例 3：portal 枚举校验先于鉴权 —— 暴露 4 个合法常量
```bash
curl "${P[@]}" "$API/shared/operator/site/list?portal=iam"
# 期望 400 {"message":"querystring/portal must be equal to constant, querystring/portal must be equal to constant, ... (×4) ... anyOf","code":"FST_ERR_VALIDATION"}
# 四个 constant 依次是 player-ops / site-ops / iam-ops / platform-ops

curl "${P[@]}" "$API/shared/operator/site/list?portal=player-ops"
# 期望 403 {"message":"Invalid permissions","code":"403"}（合法值走到权限墙）

curl "${P[@]}" "$API/shared/operator/permissions/actions/nope"
# 同款 400 常量枚举
```
注意：合法 portal 在 `/shared/operator/permissions/actions/<portal>` 上对玩家 Bearer 返回 200 但 actions 为空集（见 kb 889）——那是权限过滤，不是泄露；本条的泄露点只在**非法值触发的 400 报文**。

## 判据汇总
| 观察 | 判定 |
|---|---|
| 空 body POST operator 写路由 → 400 `FST_ERR_VALIDATION` + `body must have required property '<字段>'` | 成立，schema 校验在鉴权前 |
| 按报错逐字段补齐后 400 变 403 `Invalid permissions` | 仅 schema 泄露，权限墙未绕过（severity low） |
| `?portal=<非法值>` → 400 含 4 个 `must be equal to constant` | portal 常量枚举泄露，合法值 4 个 |
| `?portal=<合法值>` → 200（空集）或 403 | 正常权限路径，不是泄露 |
| 同 Bearer `GET /player/account` 200 回显本人 | token/站点头有效，排除误判 |
| 写路由直接 404 | Site-Domain 或环境不符（该路由为较新 build 才有） |
| 空 body 返回 400 语法错误（非 required property） | Content-Type/JSON 问题，补 `application/json` 重发 |

## 已回吐字段清单（本次新增）
- `POST /platform-ops/site`: `name`, `domains`(array), `type`
- `POST /site-ops/provider`: `name`, `category`, `type`, `config`, `secrets`
- `GET /shared/operator/site/list`: `portal` ∈ {player-ops, site-ops, iam-ops, platform-ops}
- `GET /shared/operator/permissions/actions/{portal}`: 同上 4 个常量

## 与既有条目的关系
- kb 862：staging build 1.0.0-15608 的 iam-ops/player-ops/site-ops 写路由（accounts、permissions、tags、ban、games、purchase-packs）。本条是**另外两条新写路由 + 生产环境 + portal 枚举**，且 862 明确要求生产侧另条记录，故独立成条，不覆盖。
- kb 889：生产 `/shared/operator/permissions/actions/{合法 portal}` 对玩家 Bearer 恒返空集（负面对照）。本条不与之冲突：泄露发生在非法 portal 的 400 报文里。
