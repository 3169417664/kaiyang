# cardcrypted partner 门户 pending status 门禁覆盖不全（wallet.* 三条写 mutation 未挂门禁）

## 一、一句话结论

同一未激活（`status=pending`）的 `partner_admin` 会话下：

| 过程 | 结果 | 含义 |
|---|---|---|
| `partner.portal.gateways.list` / `gateways.save`（空体） | `403` `This partner account is not active yet.` code `-32003`，`zodError:null` | status 门在位，且先于 zod |
| `partner.portal.wallet.topUp`（空体） | `400` + 完整 `zodError.fieldErrors{amountUsd,gatewayId}` | **已穿过鉴权/status 层**，门禁未覆盖该 mutation |
| `partner.portal.wallet.setLowBalance` `{"amountUsd":0.01}` | `200 {"ok":true}`；`wallet.get` 回读 `lowBalanceUsd` 由 `null` → `0.01` | 越权写**真实落库** |
| `partner.portal.wallet.payFees` | `200 {"paid":0,"open":0,"owedUsd":0,"reactivated":false}` | 可调，但不激活账号 |

即：pending 门禁不是全局中间件，而是逐 mutation 手挂；`wallet` 组三条写 mutation 漏挂。

## 二、前置条件

1. 自建 pending partner_admin：`POST /api/trpc/partner.register`
   body：`{"businessName":...,"kyb":{...},"admin":{"name":...,"email":...,"password":...},"captchaToken":"<Turnstile token ~773B>"}`
   → `200 {"result":{"data":{"partnerId":"<PARTNER_ID>","status":"pending","statusToken":"<REDACTED>"}}}`
2. captchaToken 必须与注册请求在**同一浏览器上下文 + 同一出口 IP** 内 mint（本次用 Playwright chromium headful + 住宅代理）。
3. 邮箱验证（一次性邮箱 mail.tm 即可）。
4. **live 会话绑定 UA + 出口 IP**：所有后续请求必须在同一次 chromium 进程内用 `page.evaluate` + `fetch(url,{credentials:'include'})` 发出；用 curl 从另一进程重放会 401（这是最常见的假阴性）。
5. 先自证会话有效：`GET /api/auth/get-session` → 200 且 `user.role=partner_admin`、`emailVerified=true`。

## 三、复现步骤（同一会话，顺序执行）

### 0) 会话自证 —— 排除 401 假阴性
```
GET /api/auth/get-session
→ 200 {"user":{"role":"partner_admin","emailVerified":true,"partnerId":"<PARTNER_ID>"}}
```

### 1) 对照组：status 门在位，且先于 zod
```
POST /api/trpc/partner.portal.gateways.list    body {}
→ 403 {"message":"This partner account is not active yet.","code":-32003,
       "data":{"code":"FORBIDDEN","httpStatus":403,
               "path":"partner.portal.gateways.list","zodError":null}}

POST /api/trpc/partner.portal.gateways.save    body {}
→ 403 同上，zodError:null
```
`zodError:null` 是关键：说明在参数校验**之前**就被 status 门拦下 —— 这才是「门在位」的判据。

### 2) 命题：同一会话对 wallet.topUp 空体
```
POST /api/trpc/partner.portal.wallet.topUp     body {}
→ 400 {"error":{"code":-32600,"data":{"code":"BAD_REQUEST",
        "path":"partner.portal.wallet.topUp",
        "zodError":{"fieldErrors":{
          "amountUsd":["Invalid input: expected number, received undefined"],
          "gatewayId":["Invalid input: expected string, received undefined"]}}}}}
```
类型探测确认 DTO 契约：
```
{"amountUsd":"abc","gatewayId":123}                → 400（received string / received number）
{"amountUsd":0.01,"gatewayId":"not-a-uuid"}        → 400 {"fieldErrors":{"gatewayId":["Invalid UUID"]}}
```
⇒ `amountUsd: number`、`gatewayId: uuid string`，且校验发生在身份/status 判定之后（否则应是 403）。

### 3) 真写：setLowBalance（决定性）
```
POST /api/trpc/partner.portal.wallet.setLowBalance   {"amountUsd":0.01}
→ 200 {"result":{"data":{"ok":true}}}

GET /api/trpc/partner.portal.wallet.get
→ 200 {"balanceUsd":0,"lowBalanceUsd":0.01,"transactions":[],"total":0,"fees":[]}
```
`lowBalanceUsd` 此前为 `null`，写后回读为 `0.01` ⇒ 不是「接口受理」，是**真实落库**。

### 4) payFees：可调但不激活
```
POST /api/trpc/partner.portal.wallet.payFees   body {}  /  {"amountUsd":0.01}
→ 200 {"result":{"data":{"paid":0,"open":0,"owedUsd":0,"reactivated":false}}}

GET /api/trpc/partner.registrationStatus
→ 200 {"status":"pending"}          # 未转 active
```

### 5) 链为何止步（不夸大）
```
POST /api/trpc/partner.portal.wallet.topUp
     {"amountUsd":0.01,"gatewayId":"00000000-0000-4000-8000-000000000000"}
→ 404 {"error":{"message":"Payment method not available.","code":-32004,
        "data":{"code":"NOT_FOUND","httpStatus":404,"path":"partner.portal.wallet.topUp"}}}
```
造网关的唯一入口 `gateways.save` 被 403 锁死 ⇒ 拿不到任何真实启用的 gateway UUID ⇒ 无网关时 topUp 一律 404 ⇒ **无法把余额从 0 推高**。本条是「访问控制门禁覆盖面不一致 + 一条 200 的真写」，不是造币/支付绕过。

## 四、判据表（缺一不可）

| 观测 | 结论 |
|---|---|
| gateways.save 空体 → 403 且 `zodError:null` | status 门在位且先于 zod（对照成立） |
| wallet.topUp 空体 → 400 + fieldErrors | 该 mutation 未挂 status 门（已到 DTO 层） |
| setLowBalance → 200 且 wallet.get 回读变化 | 「未挂门禁」升级为「真实越权写」 |
| payFees → 200 且 reactivated:false / status 仍 pending | 不能借此转 active（边界） |

## 五、证伪条件 / 常见误判

- 若同一 pending live 会话对 `wallet.topUp` 空体返回 **403 not active yet**（而非 400+fieldErrors）→「未挂门禁」不成立。
- 若 `setLowBalance` 返回非 200，或 `wallet.get` 回读 `lowBalanceUsd` 未变 →「真写」不成立。
- 若 `payFees` 返回 `reactivated:true` 或 `registrationStatus` 转 active →「不激活」不成立。
- 若 `gateways.save` 空体返回 400 zod →「门禁先于 zod」不成立。
- 只看到 `wallet.topUp` 的 400 就下结论是**误判**：必须带 `gateways.save` 的 403 对照，403/400 的分叉才是缺陷证据。
- 用 curl 从另一进程重放会拿到 401，别当成「已修复」。

## 六、修复建议

把 status 校验提升为 `partner.portal.*` 路由级中间件（或 tRPC base procedure 统一断言 `status==='active'`），不要逐 resolver 手挂；为 `wallet.*` 三条写 mutation 补回归用例（pending 会话调用应统一 403）。