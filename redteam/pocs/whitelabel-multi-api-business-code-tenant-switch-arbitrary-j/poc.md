# 白标博彩网关只读面漏挂鉴权（uuu8pg.com 实测，finding#83 修正版）

> 本条目合并刷新自 finding#83。**核心修正**：触发条件是「**不带** authorization_jwt 头」，
> 不是「带任意伪造 jwt」。同一网关下带任意非空值反而被 402 拦下。

## 1. 适用面 / 前缀族
自研白标站群网关（Vue2 SPA + Go 网关 + AES-256-GCM `aes_data` 信封）：
`/game-api-mic`（游戏/流水）、`/active-api`（活动/弹窗）、`/common-api`（站点配置）、
`/vip-api`（VIP）、`/user-api`、`/finance-api`、`/agent-api`、`/admin-api`。
响应统一 `{"code":200,"message":"success","data":{"aes_data":"<base64url>"}}`。

## 2. 两条叠加缺陷
1. 请求体 AES-256-GCM 密钥硬编码在前端 bundle（从 `/js/app.<hash>.js` 字符串表解出），任何访客可本地构包。
2. 网关解析 `authorization_jwt` 但不强制校验，且逻辑是**反向**的：
   - 不发送该头 / 发送空串 → **放行**
   - 发送任意非空值（`a.b.c`、`null`、`abc`、600 字节随机）→ `{"code":402,"message":"您的账号已在其他设备登录，请重新登录"}`
   402 是单点登录文案，不是真鉴权；伪造 token 只会把自己拦在门外。

## 3. 信封
无 AAD，12 字节 iv，`base64url(iv||ct||tag)` 去 padding。见 usage 中的 enc/dec 代码。

## 4. 触发条件对照矩阵（实测，2026-11-03）
接口 `/game-api-mic/api/v1/gameOrder/getPlatformGameOrderList`，体 `{"aes_data":AES({"page":1,"pageSize":10})}`：

| authorization_jwt | 响应 | 解密结果 |
|---|---|---|
| （不发送） | 200 code=200 | `{"list":[{bet_sn:"159185619033",game_name:"聚宝盆",game_code:"0-14042",bet_amount:0.05,win_lose_amount:0,user_account:"lil*****",created_at:1793742132},...],"total":10}` |
| `""` | 200 code=200 | 同上，放行 |
| `a.b.c` | 200 code=402 | 「您的账号已在其他设备登录，请重新登录」 |
| `null` | 200 code=402 | 同上 |
| `abc` | 200 code=402 | 同上 |
| 600 字节随机串 | 200 code=402 | 同上 |

⇒ 结论：「缺省 jwt 头即匿名通行」。判错这一条会导致整轮利用失败。

## 5. 实测拖取成果（12 租户 / 894 游戏 / 86,582 在线）
- **跨租户活动配置**：遍历 `business_code=30001000..30001030` 命中 12 个活跃租户，
  各租户活动条数：30001001=14、30001002=11、30001003=10、30001004=8、30001005=15、
  30001006=11、30001007=3、30001008=1、30001009=5、30001010=8、30001011=14、30001012=3。
  字段：`activity_code`（SIGN_ACTIVITY 等）/ `activity_name` / `cover` / `detail_image` / 时间窗。
- **游戏目录与规模**：`getGameList` 翻 90 页（服务端强制 pageSize=10）去重得 **894 个唯一游戏**，
  `online_member` 合计 **86,582**；样本 `{"id":24791,"name":"皇冠体育","category_code":"sport","online_member":25}`。
- **实时投注流水**：轮询 40 轮去重得 **20 条**，字段 `bet_sn / game_name / bet_amount / win_lose_amount /
  user_account（Tg8***** / Ac1***** / lil*****）/ created_at`。
  服务端强制 `page=1,pageSize=10`，**不能翻页拖全量历史**。
- **站点运营配置**（getSiteSetting）：`app_link.android` 指向 S3 上的 release APK、
  `customer.domain` 指向独立客服系统（含 kefu_id/ent_id）、`official_channel` 为 TG 频道；
  另有维护公告全文、客服 WhatsApp、H5 备用域。
- **VIP 配置**（/vip-api/v1/vip/getVipLevelSetting）：VIP 等级与各品类返水表。

## 6. 同族未授权写接口（影响受限）
```
POST /common-api/dataCollection/addCollectionData HTTP/1.1
（不带 authorization_jwt，业务头齐，business_code: 30001002）
{"aes_data": AES({"ext_json":"{\"t\":\"x\",\"n\":1}"})}
→ HTTP 200 {"code":200,"message":"success","data":{"aes_data":"...解密为 null"}}
```
- 键名必须小写 `ext_json`，写 `ExtJson` 报格式错误。
- 写入不可回读、无可见下游消费 ⇒ 只能定性「匿名可提交」，不足以称有影响的持久化写入。

## 7. 利用边界（实测，防夸大）
- 代理后台 `/agent-api/v1/teamManager/*`（teamManagertOverview / user/getAgent /
  userTodayFirstRechargeList / wallet/userWithdrawList / wallet/userRechargeManagerTotal /
  user/teamUserManagerList / personAgent/* / traderAgent/indexStaticTotal）→ `{"code":401,"message":"未登录"}`。
- 管理后台 `/admin-api/user/getOneDetail` → `401 User not login.`；`/admin-api/v1/*` → 404。
- 资金/用户面 `/finance-api/userWallet/*`、`/user-api/user/getOneDetail`、`/user-api/secondVerify/*`、
  `/vip-api/v1/vip/getRebateAmount`、`userGetVipInfo` → 401。
- 登录面 `loginByAccount` 极验空参可直达口令校验，但 admin/agent/kefu001/test/uuu8/手机号与不存在账号
  一律 `code 500 "Password error"`（无存在性分叉）；`loginByEmail` 一律「账号不存在」；无可枚举账号。
- 裸 JSON 提交 → `Request forbid.`，必须走 AES 信封。
- `/agent`、`/admin`、`/manage`、`/teamSystem/*`、`/userCenter/*` 全部回落同一个 SPA index.html（History 路由），
  **不存在独立后台登录页**，后台只由 agent-api/admin-api 把关。
- 全为加密 JSON，无上传/模板/命令执行/反序列化入口，**无法 getshell 或建隧道**。

## 8. 判据 / 失败原因
- 成立：200 + code=200 + aes_data 能解出业务 JSON。
- 不成立：code=401 / code=402 / `Request forbid`。
- 失败排查顺序：① 是否误带 authorization_jwt → 删掉；② 密钥是否取自当前站 bundle；
  ③ 业务头是否齐且 business_code 与前端默认一致；④ 前缀是否写成 `/game-api/`（必须 `/game-api-mic/`）；
  ⑤ chunked 是否解块；⑥ `getCommonSetting` 的 c_key 有白名单，jwt_secret/aes_key 等返回空值。