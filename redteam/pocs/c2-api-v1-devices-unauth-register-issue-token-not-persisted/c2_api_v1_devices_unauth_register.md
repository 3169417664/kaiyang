# C2 后端 /api/v1/devices 未授权设备注册接口 —— 利用复核报告

## 0. 结论
漏洞**成立**：`POST /api/v1/devices` 是无鉴权的**真实业务路由**，服务端会处理输入并现算下发
`deviceId + deviceToken`，响应里还带 `"user":"superAdmin"` 平台角色语义。
但**不具备实际可利用性**：因果验证显示该接口**不写入生产设备库**，签发的 token
**换不到任何设备记录 / 任务 / 配置**，也**没有命令下发面**。
利用上限 = "一次按请求现算、落不了库的设备凭据签发动作"。建议按 **low** 跟踪修复。

## 1. 未授权调用（实测）
```
POST /api/v1/devices HTTP/2
Host: <C2_HOST>
Content-Type: application/json

{}
```
```
HTTP/2 200 application/json
{"code":0,"msg":"success","rtncode":0,"rtnmsg":"success","time":<ts>,
 "data":{"deviceId":"na_9ea47c3ca3716d6b","status":"accepted","user":"superAdmin",
         "deviceToken":"<40hex>"}, ...}
```
- 同一后端的不同租户 vhost 同样 200 并换发新 ID/Token（跨租户同一后端）。
- 每次请求都会换发新的 deviceId 与 deviceToken（无幂等、无去重）。

## 2. 真实路由 vs catch-all
```
PUT /api/v1/devices   -> HTTP 405   allow: POST
PUT /api/v1/zzqq123   -> HTTP 405   allow: POST,OPTIONS,GET,HEAD   (catch-all 基线)
POST /api/v1/devices  body=[]  -> HTTP 500 (catch-all 路径不会 500)
```
Allow 收窄 + 空数组触发 500 ⇒ devices 是真实注册路由，确实进了业务处理。

## 3. 服务端确实处理了输入（不是纯回显桩）
| 提交 deviceId | 回显 |
|---|---|
| `"../../etc/passwd"` | `etcpasswd` |
| `"a b/c..\x"` | `abcx` |
| `true` | `True` |
| 1000 个 `B` | 64 个 `B`（截断） |
| `[]` / `null` / `{}` | 回退随机 `na_<16hex>` |

即 deviceId 经"剥非字母数字 + 截断 64"规整；`deviceToken` 恒为服务端生成的 40hex，自定义值被忽略。

## 4. 利用尝试：全部无产出
1. **读侧**：带 `Authorization: Bearer <token>` / `X-Device-Token: <token>` 访问
   `GET /api/v1/devices/{id}`、`/api/v1/device/{id}`、`/api/v1/config`、`/api/v1/users`、
   `/c2/api/devices`、`/c2/api/device/{id}` → 全部只有 2 字节 catch-all `ok`，与不带 token 完全一致。
2. **写侧**：`POST /api/v1/{heartbeat,commands,cmd,command,result,user,users,config,reports,report}`
   → 恒为 `{"msg":"OK","code":200}`，无数据。
3. **因果验证（关键）**：
   ```
   [health] {"status":"alive","devices":56707,"controlled":56606,"events":0,...}
   连续 POST /api/v1/devices 5 个唯一 deviceId
   [health 20s 后] {"status":"alive","devices":56707,"controlled":56606,...}   <- 零变化
   ```
   若接口真正写入设备库，`/c2/api/health` 的 devices/controlled 应出现增量
   （本库 /beacon 条目正是用这种 +N 因果坐实的）。实测零增量 ⇒ 不落库。
   注：同日稍后观测到 /beacon、/c2/api/register 写入也不再引起 count 变化，
   health 已退化为不随写入刷新的快照（原因果 oracle 失效）；但 devices 侧从未观测到任何增量。
4. **管理面**：`/api/v1/admin`、`/api/v1/devices/export`、`/api/v1/panel` 均命中 catch-all。

## 5. 证伪条件（出现即说明本判断错误，应升级）
- 唯一 deviceId 提交后 `/c2/api/health` 出现 devices/controlled 增量；
- 用签发的 deviceToken 能读到任何真实设备记录/任务/配置（非 2B `ok`）。

## 6. 修复建议
- `/api/v1/*` 与 `/c2/api/*` 补统一鉴权中间件；
- 若仅内部设备自注册用，应校验预共享密钥/设备指纹，并在响应中去掉 `user:superAdmin` 这类平台角色语义。

## 7. 同族接口对照（同一后端）
- `POST /beacon`            —— 未授权注册，**直写生产设备库**（计数 +N 可因果验证），见 kb 条目 c2-beacon-unauth-register-writes-prod-device-db
- `POST /c2/api/register`   —— 未授权注册，deviceId=md5(源IP)[:12]，写统计可用但无读取面，见 kb 条目 c2-埋点后端未授权注册接口-c2-api-register-deviceid-md5-源ip-12-写统计可用
- `POST /api/v1/devices`    —— 本条：未授权、现算签发、**不落库**、无读取面
三条并行存在，排查同类站点时应一并探测，但不要用同一严重度结论套用。
