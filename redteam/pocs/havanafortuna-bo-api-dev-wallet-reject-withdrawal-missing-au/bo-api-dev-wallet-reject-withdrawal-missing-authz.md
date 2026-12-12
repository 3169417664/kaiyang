# bo-api-dev 管理端 POST /api/v1/wallet/reject/withdrawal 缺失鉴权

## 结论
`/api/v1` 管理路由的鉴权守卫漏挂。同组管理动作在零凭证下统一 403 `UnAuthorize(3018)`，
唯独 `POST /wallet/reject/withdrawal` 直接进入业务层，返回业务错误 `WithdrawRequestNotFound(3039)`。

定性依据：返回的是**业务层查库后的错误码**而不是鉴权错误码，说明处理函数已在无凭证下执行。

## 前置条件
- 能访问 `bo-api-dev.<主域>`（dev 环境直连 AWS ALB，无 Cloudflare / Access 门禁）
- 不需要任何账号、token、Origin、Cookie
- 本机必须 `--noproxy '*'`（走代理会到别的边缘）

## 请求与回显（2026-11-06 实测原文）

### 步骤 1 —— 路由存在，参数校验先于鉴权
```
POST /api/v1/wallet/reject/withdrawal HTTP/1.1
Host: bo-api-dev.<主域>
Content-Type: application/json

{}
```
```
HTTP 400
{"errors":{"error":"RequestValidationError","code":1002,
  "explanation":{"body":["data must have required property 'withdrawalId'"]}}}
```

### 步骤 2 —— 无凭证执行到业务层（核心证据）
```
POST /api/v1/wallet/reject/withdrawal HTTP/1.1
Host: bo-api-dev.<主域>
Content-Type: application/json

{"withdrawalId":999999}
```
```
HTTP 400
{"data":{},"errors":{"statusCode":400,"error":"WithdrawRequestNotFound",
  "message":"Withdrawal request not found.","code":3039}}
```

### 步骤 3 —— 对照组（证明不是“dev 整体不鉴权”）
```
POST /api/v1/wallet/approve/withdrawal
POST /api/v1/bonus/drop-bonus
POST /api/v1/settings/withdrawal-limits
POST /api/v1/settings/kill-switch
POST /api/v1/admin/toggle
POST /api/v1/wallet/revert-purchase
```
以上同样零凭证 + `{}` body，全部返回：
```
HTTP 403 {"data":{},"errors":{"statusCode":403,"error":"UnAuthorize","code":3018}}
```

## 判据速查
| 现象 | 含义 |
|---|---|
| 400 `RequestValidationError` 1002 | 缺参数，参数校验层（Jackson/AJV），说明路由存在 |
| 400 `WithdrawRequestNotFound` 3039 | **鉴权缺失**：业务层已执行并查过库 |
| 403 `UnAuthorize` 3018 | 该路由有鉴权守卫（基线/已修补） |
| 404 | 域名/前缀错，或打到了没有该路由的环境 |

## 影响面
reject 是提现单审阅流程中的管理动作。缺失鉴权意味着任何能访问该 dev ALB 的人都可以
按 withdrawalId 拒绝提现单——可用于卡单、制造出款失败、干扰对账与回调链路。

## 注意事项
- 只用不存在的 id 做零副作用定性；真实单状态变更需在授权测试环境、用自建账号的测试单。
- 本次未做真实改单（dev 无自建可用提现单），因此定性为“处理逻辑在无凭证下可达”，
  而非“已实际拒绝某单”。
- 同源 prod 侧（`bo-api.<主域>` / `api.<主域>`）鉴权口径可能不同，不要拿 dev 的结论直接套。
