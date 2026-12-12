# 分享码接口签名规范化缺陷 → query 参数注入

## 1. 适用面与前置
- 端点：`POST /api/center/activity/redPacket/helpOpen`、`/api/center/activity/redPacket/helpInfo`（JSON 信封 `{"result","info","data","arrs","success"}`）
- 需要：一个已注册测试账号。`POST /api/center/login` 返回 `token` 与 `secretKey`，每次请求重新登录取一对新的更稳。
- 签名算法（前端明文可读）：
  `r = md5(token + secretKey + time + <querystring> + md5(""))`，`time` 为毫秒时间戳，头里分别放 `token` / `time` / `r`。
- 关键点：`<querystring>` 里放什么，决定了签名通不通过 —— 这正是漏洞点。

## 2. 判定流程（四发定性）

### ① 基线与阴性门禁
```
POST /api/center/activity/redPacket/helpOpen?shareCode=ARXMARK10055 HTTP/1.1
Host: <api-host>
```
- 无头：`200 {"result":0,"info":"403 Forbidden.","success":false}`（76B）
- 带合法 token+签名：`200 {"result":30007,"info":"Share code invalid.","data":null,"arrs":null,"success":false}`
  → 30007 说明「签名过了、业务层说分享码无效」，这就是后续所有对照的落脚点。
- `helpInfo` 同形请求有 token 也只回 `500 The system is busy`，不做业务判据。

### ② 排序规范化证明（核心判据）
```
q1 = shareCode=ARXMARK10055&k=v        sign=raw      -> 403 Forbidden
q2 = k=v&shareCode=ARXMARK10055        sign=sorted   -> 30007
```
同一 token/time，只改签名串顺序，结果分叉 → 证明服务端**不是**校验原始 query 串，
而是把参数解析成表后按**参数名升序**重拼。`k=v` 被纳入签名串，说明注入参数确实进了服务端参数表。
用 `a=1` 复测可二次印证（raw→403，`a=1&shareCode=...`→30007）。

### ③ 注入成立：字典序在 shareCode 之后的键
```
q = shareCode=ARXMARK10055&userId=23181051   sign=raw -> 30007
q = shareCode=ARXMARK10055&zzz=1             sign=raw -> 30007
```
因为 `"shareCode" < "userId" < "zzz"`，raw 顺序天然等于排序串，
所以**前端原始签名逻辑无需任何改动**，额外参数就被接受。

### ④ 值解码语义
- `q=shareCode=ARXMARK10055%27`：用解码值 `shareCode=ARXMARK10055'` 签名 → 30007；用 `%27` 原串签名 → 403。
  → 服务端对值做 URL 解码后再拼签名串。
- `q=shareCode=ARXMARK10055%26userId%3D1`：两种签名方式都 403 → 编码进 query 的方式 fail-closed，不可用。
- `shareCode=ARXMARK10055'`（合法签名）与无害标记回包逐字段一致，无 SQL 报错分叉 → SQL 面无入口。

## 3. 投递载体：分享页 path 段
```
GET /share/ARX1&userId=1/redabcgh.html HTTP/1.1
Host: <share-site>
```
- 返回 200，页面 `meta content="https://.../share/ARX1&userId=1/redabcgh.html"` —— **裸 & 未被编码**。
- 页面 `base.js` 取 `pathDArr[length-2]` 作 shareCode 写入 localStorage，只按 `/` 切分、不 decode。
- 于是 `<seg>` 段即 `ARX1&userId=1`，前端拼出的签名 query 就是
  `shareCode=ARX1&userId=1`，**字典序天然成立**，已登录受害者的浏览器发出的请求签名有效。

## 4. 稳定性与边界
- 参数名升序、值解码，这两条各 3/3、2/2 稳定。
- 业务层是否真正消费注入参数：未观测到（无效分享码提前 return 30007 短路），
  所以本条只能定级「参数注入 / 签名规范化缺陷」。
  想升档必须拿到一个**有效分享码**，再看注入键（userId/type/zzz）是否改变 data 里的实际返回。

## 5. 常见失败原因
| 现象 | 原因 |
|---|---|
| 带注入参数 raw 签名 403 | 注入键字典序小于 `shareCode`（如 a/k），必须改成排序串或换键名 |
| 改成排序串仍 403 | 值里做了 `%XX` 编码却没按解码值签名 |
| `%26userId%3D1` 走不通 | query 编码注入被 fail-closed，改用裸 `&` 拼在 path 段 |
| 一切 403 | 未带 `token/time/r`，或 `time` 与签名时不一致 |
| 分享页 404/默认页 | `<code>.html` 段需为白名单值（如 `redabcgh`），且域名可能解析到已删的边缘，需固定到仍承载该 vhost 的源站 |