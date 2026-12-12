# 零凭据 lobby 配置接口泄露 EngageLab 推送主凭证 —— 凭证有效性判定与能力边界

## 适用条件
目标为同类「H5 资金盘/博彩盘」模板站（lobby 前端 Vite/Vue3 + /hall/api/lobby/*，头族 siteCode/domain/platformType/currency/language/timestamp/nonce）。
同族接口普遍**不校验 sign、不校验 token**，配置树整棵下发。

## 判据（一发定生死）
```
GET /hall/api/lobby/webapi/optimizationV2/site/config
Host: <后端域名>
siteCode: <N>; domain: <站点域>; platformType: 5; currency: CNY; language: zh-CN
timestamp: <unix>; nonce: <uuid>
（无 token / 无 sign / 无 cookie）
```
响应 200 且含 `data.engageLabWebPush.{webKey,webMasterSecret}` → 泄露成立。
同族二次确认：`GET /hall/api/lobby/injectedDataConfig` → `data.optimizationConfig.engageLabWebPush` 同值。

## 关键一步：凭证有效性必须证（不然只是"疑似泄露"）
EngageLab REST 用 HTTP Basic：`Authorization: Basic base64(appKey:masterSecret)`。
四个数据中心逐一对照，**同时**用伪造 masterSecret（同 webKey + 24 个 0）做 A/B：

| Base URL | 真凭证 | 伪造 |
|---|---|---|
| webpushapi-sgp / -hk / -defra / -usva | 200 或 400/21038 | 401/21004 basic auth failed |

- 只有真实归属 DC 会出现 `21038 push permission denied!` 或 200；其余 DC 一律 `401/27001 app_key does not exist or basic info is invalid` → 用这两档差异同时**定位数据中心**与**证明凭证有效**。
- 已认证只读端点（都不产生推送流量）：
  - `GET /v4/app/vip/status` → `{"vip_status":-2,"vip_end_time":<unix>}`（套餐状态，-2 且 end_time 在过去 = 套餐过期）
  - `GET /v4/schedules?page=1` → 定时任务台账（`total_count/total_pages/page/schedules`）
  - `GET /v4/aliases/<alias>` → `{"registration_ids":...}`（别名→设备绑定）
  - `GET /v4/devices/<非法id>` → `400/27005 registration id is illegal`（已过鉴权层）

## 坑
1. `21038 push permission denied!` **不是凭证错**，是应用套餐/权限闸门。用伪造凭证的 `401/21004` 与它区分。
2. 写侧同一闸门：`POST /v4/push` 与 `POST /v4/schedules` 都会返回 `21038` / `28102 push param is nil or invalid,push permission denied!`。定时任务必须按官方结构 `{name,enabled:true,trigger:{single:{time,zone_type}},push:{...}}`，缺 `trigger` 报 `28100 trigger is missed`、缺 `enabled` 报 `enabled is missed` —— 但这些参数错误会掩盖 21038，别误读为"结构对了就能打"。
3. 凭证不跨产品复用：`pushapi-sgp.engagelab.com`（AppPush）用同凭证 → `401/27001`。想伪造推送/短信验证码这条路走不通。
4. 别用 `to:"all"` 做能力测试 —— 套餐正常时会真的全量广播。只用 `to:""` 或 `registration_id:[]`。
5. 同族 API 的 `sign` 头后端普遍不校验（传字面量 `abc` 也放行），因此配置面枚举可完全脚本化。

## 下游
配置树还吐 OSS/S3 bucket 名、客户端 APK 直链（HEAD 取 `Content-Length`/`Content-Type` 确认完整包，可逆向取接口与密钥）、客服系统 IP:端口、官方引流邮箱、马甲应用商店链接、活动排期文案（publicityInfo）。
对象存储：OSS 静态托管根路径返回 SPA HTML（不可列）；S3 根 `?list-type=2` → 403（不可列）。