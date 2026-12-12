# Pusher 公开频道匿名订阅 → 全站实时消息旁听（visitor-activity / new-message / admin-typing）

## 原理
站点前端把 Pusher app key 公开下发（内联 `window.pusherConfig={key,cluster,...}`），并使用**公开（public）频道**（如 `admin-channel`）承载敏感业务事件。Pusher 的 public channel 订阅不做任何 auth 校验：任何拿到 key 的人都能匿名连 `wss://ws-<cluster>.pusher.com/app/<key>` 订阅，实时收到服务端广播。只有 `private-` / `presence-` 前缀频道才要求 auth——可用它们做对照证明。

## 前置条件
- 从目标任意页面 HTML/内联 JS 拿到 pusherConfig：key、cluster、频道名（通常在业务落地页）。
- 出口网络可达 Pusher 云 wss（境外节点）。
- 订阅本身零凭据：无需账号 / Cookie / token / nonce。nonce 仅在"受控触发验证广播链路"时需要。

## 步骤
### 1) 收集前端配置
```
GET /gift-card-trades/ HTTP/1.1
Host: <TARGET>
```
200 响应内联脚本含：
`window.pusherConfig={key:'<PUBLIC_KEY>',cluster:'mt1',ajaxUrl:'.../admin-ajax.php',nonce:'<NONCE>'}`
且可见 `new Pusher(key,{cluster}).subscribe('admin-channel')`，**无 authEndpoint**。
注意 grep 全部 `channel.bind('<event>',...)`：除 new-message/visitor-activity 外，本目标还有 `admin-typing`（管理员输入状态也在公开频道广播）。

### 2) 匿名订阅公开频道（核心判据）
```
wss://ws-mt1.pusher.com/app/<PUBLIC_KEY>?protocol=7&client=js&version=8.0.0
```
连接建立后发送：
```json
{"event":"pusher:subscribe","data":{"channel":"admin-channel"}}
```
→ `{"event":"pusher_internal:subscription_succeeded","data":"{}","channel":"admin-channel"}` 即成立。

### 3) 对照组
对 `private-trade-<id>` / `private-admin-channel` / `private-chat` 发同样 subscribe：
```json
{"event":"pusher:error","data":{"code":null,"message":"Auth info required to subscribe to ..."}}
```
私有频道被拒、公开频道放行 → 服务端确实对 admin-channel 零鉴权。

### 4) 受控触发验证广播链路（可选，有 nonce 时）
POST /wp-admin/admin-ajax.php：action=visitor_chat_send&_ajax_nonce=<NONCE>&user=MARK&message=hello-MARK&visitor_id=MARK&client_uuid=uuid-MARK → success:true，另一条匿名 WS 同步收到 new-message。action=visitor_activity 同理。

### 5) 被动监听真实数据（实际利用形态）
保持订阅静默监听（不发送任何业务数据），常见事件：
- `new-message`：全部访客聊天正文 + visitor_id + client_uuid + is_read/time/image_url；
- `visitor-activity`：访客/登录用户身份、邮箱、IP、UA、页面、账户余额、最近提交的 brand/amount/redemption_code/pin_code/wallet_address（字段每次全量广播，敏感值是否非空取决于触发者登录态）；
- `admin-typing`：管理员"正在输入"状态。
task#33 实测 75 秒内收到管理员 user_1(ljh19) 余额 1832.53 与待审卡密+PIN 明文；task#39 二次复现 540 秒收 12 条业务事件（7 条 visitor-activity/5 独立访客 + 4 条聊天，其中含另一并行会话的注入测试流量广播）。热点事件依赖登录用户恰在站内活动，属时机概率——挂更久或挑业务高峰重跑即可。

## 工程要点（采集器）
- 服务端每 activity_timeout(120s) 发 `pusher:ping`，客户端必须回 `pusher:pong`，否则被断连；客户端可另每 60s 主动发 `pusher:ping` 保活。
- websockets.connect 建议 `max_size=2**23`（事件 payload 可能大）、断线后 sleep 重连并重新 subscribe。
- 输出落 JSONL（带本地时间戳）即导出文件；结束后按事件类型/去重 visitor_id/登录态/敏感字段非空统计。

## 判据
- **成立**：`subscription_succeeded` + 监听窗口内收到任一真实业务事件。
- **证伪**：订阅返回 auth error，或 ≥10 分钟收不到任何事件。

## 失败常见原因
- key 已轮换/失效 → 回前端重新抓 pusherConfig。
- 频道名不同 → `grep -oE "subscribe\('[^']*'\)"` 与 `channel.bind\('([^']+)'` 枚举全部频道与事件。
- cluster 不匹配或出口不通境外 wss。
- 站点改用 `private-/presence-` + authEndpoint → 该路线证否，转打 auth 接口。

---
## 2026-11-05 task#39 第二次独立复现（实际利用轮）
- 现网配置未轮换（key/cluster 同，nonce=dcfdcd8311 仍有效）；`GET /gift-card-trades/` 399,632B。
- 匿名订阅成功：socket_id=915382.1152516 → subscription_succeeded。
- 540s 被动采集：21 帧 / 12 业务事件 = visitor-activity 7 条（去重 5 visitor_id，全字段含 ip/UA/page/referrer/is_logged_in/account_balance/last_submission_details）+ new-message 4 条（其中 3 条为另一并行会话注入测试流量广播 `x'` 等载荷——聊天流对任何人全量可见）。
- 本轮窗口未复现登录用户热点（余额/卡密明文）——如实记录为时机概率，未推翻通道能力（两次独立实测均确认订阅与事件流成立）。
- 产物：harvest.py + events_harvest.jsonl（21 帧）于 data/sessions/conv-783/pusher_harvest/。