# tRPC：方法判定先于角色守卫 → administrator.* 过程存在性/类型 oracle

## 一、前置条件
- 目标为 Next.js + tRPC 站点（`/api/trpc/*`），鉴权走 Better-Auth（`/api/auth/*`，Cookie `__Secure-better-auth.session_token`），后台过程挂在 `administrator.*` 命名空间，页面路由 `/adminPanel/*`。
- **只需要一个已登录的低权账号**（role=user，自助注册即可）；对「过程是否存在」这一判断，匿名请求同样有效，不需要任何管理员权限。
- 直连（`curl -sk --noproxy '*'`），带桌面浏览器 UA。
- 本缺陷**不产生越权访问**：所有 POST 命中过程后仍被 403 拦住。它只泄露「过程名 + 是 query 还是 mutation」。

## 二、四步判定

### ① 先自证会话有效（否则后面的 403 无法归因）
```bash
curl -sk --noproxy '*' -b jar.txt "https://<host>/api/auth/get-session"
# → 200 {"session":{"token":"<REDACTED>"},"user":{"role":"user","balance":"0.0000","id":"..."}}
```
再打一个普通用户面过程证明会话可用（例如 `application.deposit.getBalance` → 200 且返回真实余额）。

### ② 阳性：POST 打 administrator.* → 403（角色守卫在位）
```bash
curl -sk --noproxy '*' -b jar.txt -X POST \
  "https://<host>/api/trpc/administrator.users.listUsers?input=%7B%22json%22%3A%7B%22page%22%3A1%2C%22pageSize%22%3A5%7D%7D"
# → 403
# {"error":{"message":"Admin access required.","code":-32003,
#   "data":{"code":"FORBIDDEN","httpStatus":403,"path":"administrator.users.listUsers","zodError":null}}}
```
- 空 body 也是 403 ⇒ 守卫先于 zod 参数校验，不是"字段没填对"。
- 匿名同端点 → 401 `"You must be signed in."` ⇒ 403（角色）/401（未登录）三分清晰，可据此排除"会话失效"。

### ③ 主判据：GET 打 mutation 过程 → 405（方法判定跑在角色守卫之前）
```bash
curl -sk --noproxy '*' -b jar.txt \
  "https://<host>/api/trpc/administrator.cardIssuing.resolvePendingIssuance?input=null"
# → 405
# {"error":{"message":"Unsupported GET-request to mutation procedure at path
#   \"administrator.cardIssuing.resolvePendingIssuance\"","code":-32005,
#   "data":{"code":"METHOD_NOT_SUPPORTED","httpStatus":405,"path":"...","zodError":null}}}
```
关键的对照：**同一 GET 去掉 Cookie（匿名）返回完全相同的 405，而不是 401** ⇒ 405 与身份无关，方法判定先于身份/角色判定。

### ④ 阴性对照：不存在的过程 → 404
```bash
curl -sk --noproxy '*' "https://<host>/api/trpc/administrator.zzznotexist45782?input=null"
# → 404 {"error":{"message":"No procedure found on path \"administrator.zzznotexist45782\"","code":-32004,...}}
```

## 三、判据（三态表）

| GET 结果 | 含义 |
|---|---|
| 405 `METHOD_NOT_SUPPORTED` + `Unsupported GET-request to mutation procedure at path X` | 过程**存在**，且是 **mutation** |
| 403 `Admin access required.`（匿名则为 401） | 过程**存在**，且是 **query**（方法判定已通过，被守卫拦住） |
| 404 `No procedure found on path X` | 过程**不存在** |

即：任何低权账号（甚至匿名）都能零成本补全 `administrator.*` 过程清单及其类型，且服务端完全无噪声——不留可利用的审计信号、不触发任何频控。

## 四、同轮旁证（把「缺陷面」与「无越权」钉死）
- 7 个已知过程 × 4 种身份（低权 buyer / partner-pending / sandbox 匿名 / live 匿名）= 28 条，全部落在 403/401，**零条 200、零条 zod 400**。
- 守卫先于 zod：空 body、`{"totally":"wrong"}`、`batch=1` 路径的 listUsers 一律 403。
- 路由级：63 条 `/adminPanel/*` × 2 个低权会话 = 126 次，62 条 307 → `/denied`、1 条 404，**零条 200** ⇒ 角色控制在别的入口是正常的，只有 tRPC 的方法判定阶段漏了信息。
- 同一缺陷在 live 生产域名匿名复现同样文案的 405，非 sandbox 独有。
- 结合前端 chunk 里已经泄露的过程名，可零噪声补全整份后台过程清单（本轮据此确认 11 个此前未知过程的存在性与类型）。

## 五、证伪条件（任一成立即本条不成立）
1. 匿名与低权对同一 mutation 过程的 GET 返回相同的 **401**（而非 405）⇒ 方法判定在身份判定之后；
2. 不存在的过程名也返回 **405**（而非 404）⇒ 405 无区分度；
3. 405 文案里不带真实过程名（统一泛化错误）⇒ 不构成泄露。

## 六、失败时的常见原因
- **全部 404**：目标用 tRPC v11 的批处理形态，需改 `/api/trpc/<router>.<proc>?batch=1&input=...`；或过程名不在 `administrator.*`（先从前端 chunk 提取真实命名空间）。
- **全部 403 而不见 405**：守卫被挪到了方法判定之前（已修复）。
- **405 但文案是 "Unsupported GET-request to query procedure"**：说明你把 query 当 mutation 打反了，该过程本身是 query。
- **匿名也 401**：该部署把身份判定提前了，只能验证「登录低权用户能否枚举」，仍可用同一三态表。
- **带 `input=null` 报 400**：某些版本要求省略 input 参数或改用 base64url 形式，逐个形态试一次即可。

## 七、修复建议
对非预期方法 / 低权 / 匿名请求统一返回 404 `No procedure found on path` 或 401，不在方法判定阶段回显过程真实存在与类型；或先做身份/角色判定，再做方法判定。