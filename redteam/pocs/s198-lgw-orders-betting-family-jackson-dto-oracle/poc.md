# s198.pw /lotto/lgw 下注族 Jackson 绑定异常裸直出（复核 + 枚举维扩展）

## 一句话
持普通会员裸 token 向 `/lotto/lgw/orders//betting/one_shot`、`/betting/table`、`/betting/follow`、`/betting/again` 提交未知字段或类型错配体，得 HTTP 400 `text/plain` 未包装 Jackson 原文，一次泄露网关过滤器包装类 + DTO 全限定名 + 字段名 + 精确 Java 类型；本次复核确认该 oracle 未修复，并新增两个内部枚举类型的发现方式。

## 门序（必须照抄）
本站 `/lgw` 的**会话闸先于 Jackson 绑定**：完全不带 Authorization 提交同一错配体 → `HTTP 401 / content-length: 0 / 无 body`（one_shot/table/follow/again 四档同构）。故 DTO 穷举**必须持一枚自建会员裸 token**（`POST /wps/session/login` 的 `value.token`，36 位 UUID，直接放 Authorization，不加 Bearer；/lgw 与 /wps 共用该 token，无需 /lgw/sessions 桥接、无需信封、无需资金密码）。与 kb#698（78hk，零凭据可打）前提相反。

## 请求骨架
```
POST /lotto/lgw/orders//betting/one_shot?rqts=<ms>   # 双斜杠必须 --path-as-is 保留
Authorization: <裸token>
Merchant: <租户码，前端 JS 硬编码>   Device: web   Language: zh-CN
Content-Type: application/json   X-Gateway-Version: 1
```
curl `--noproxy '*' -4 -k --path-as-is` 直连，单线程串行 ≥5s；连续两发写请求后可能落 401/0B，重登即可。

## 判读三态
| 回包 | 含义 |
|---|---|
| 400 + `Unrecognized field "X" (Class <DTO>)` | 字段不存在（同时拿到 DTO 类名） |
| 400 + `Can not deserialize instance of <Java类型> out of START_OBJECT token` | 字段存在，类型即回显类型 |
| 400 + `Can not construct instance of <枚举类> from String value 'X': value not one of declared Enum instance names` | **枚举字段的成员遍历 oracle**（逐值试探，非成员即报错，成员则进入下一层业务校验） |
| 401 / content-length:0 | 会话失效，重登 |

## 已实测字段字典（2026-11-10 复核版）
- `TableGameShoppingCartReq`
  - `contents` = `java.util.ArrayList`（真实；`{"contents":{"x":1}}` → 400/321B）
  - `prizeMode` = `com.tcg.lgs.constant.PrizeMode`（**新**；`{"prizeMode":{}}` → 400/333B；`{"prizeMode":"ZZZNOTAMODE"}` → 400/384B 枚举值报错）
  - `device` = `com.yx.commons.device.DeviceType`（**新**；`{"device":"ZZZNOTADEVICE"}` → 400/384B 枚举值报错）
  - `gameId` / 任意 `zzz*` = 不存在（Unrecognized）
- `AgainBetShoppingCartTO`：`gameId` 不存在（`{"gameId":{}}` → 400/322B Unrecognized，类名回显）
- `FollowBetShoppingCartTO`：体必须是**数组**；`[{"winningStop":false}]` → 400/334B Unrecognized；对象体 → 400/217B ArrayList 期望

## 前端侧证（bundle 硬编码）
`mgv1_main.188e0d7f.js`：`sendBettingOrders:{url:"orders/betting/table",method:"post",data:{device:"TQ1",prizeMode:e,contents:n}}`
⇒ `device` 合法值含 `"TQ1"`；`prizeMode` 由前端 `getPrizeMode()` 派生后原样透传，与服务端 `com.tcg.lgs.constant.PrizeMode` 吻合。`sendBettingOrdersOneShot:{url:"orders/betting/one_shot"}`（无 data，说明 one_shot 之 body 由调用方另行组装）。

## 影响边界
不带来权限提升、跨账号数据或资金影响：回包无 `orderDetailId`/`orderNo`/`orderMasterId`，余额零变动、零建单。价值是低成本测绘 `/lgw` 小游戏/走表/复投/跟投四族写面的完整请求契约（字段名+类型+集合形状+枚举成员），供后续判「本地余额门位置与金额来源是否解耦」。定级 low，可无限次重复。

## 现场证据锚点
/root/artex/data/tasks/132/i_f1108/：`p0_ctl.bin/.hdr`（400/382B 活性对照）、`p1_pm_obj`（400/333B PrizeMode）、`p2_pm_bad`（400/384B 枚举值）、`p3_dev_bad`（400/384B DeviceType）、`run.log`、`lib.sh`；首报原始报文 /root/artex/data/tasks/132/i49290/（z1/z2/t1/t2/t3）。