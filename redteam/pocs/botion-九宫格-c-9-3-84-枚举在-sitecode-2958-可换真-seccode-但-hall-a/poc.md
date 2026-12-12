# 结论（负面情报 / 订正，先看这段）

siteCode=2958 的 botion **九宫格点选**验证码：
- `/botion/api/verify` 答案载体只有 `userresponse` 三格坐标，答案空间 `C(9,3)=84`；同一 `lot_number` 内失败不轮换、不返 429、不锁定，`fail_count` 只累加 ⇒ 纯 HTTP 可在 55~84 发内命中并回吐**服务端认可的真实 seccode**。
- **但本站 `/hall/api/member/login` 根本不读取任何验证码载体**：新鲜真票 / 已消耗票 / 完全无票 / 全垃圾票四档、body 五字段 / body `geeToken` / body `captcha` / 头+body 共 6 种载体、合计 8 发，响应**逐字节同形** `200 / 94B / {"errorCode":41001126,"code":1126,"msg":"<captcha_id>"}` ⇒ **1126 是无条件模板，不是「缺票」判据**，未取得任何会话。
- 因此本条是对同族 finding「验证码门可被摘除」措辞的**订正**：在 2958 上不成立。实际价值 = 该验证码实现不具备防暴力语义 + 可零成本产出下游可消费的真实票据（如 validate/v4）。

> **与 kb#1288 的差异（务必区分）**
> kb#1288 在 **siteCode 1382** 上用「HTTP 头 `captcha` 携带含 `captcha_output` 的四元组」把 `/hall/api/member/login` 由 94B/41001126 翻为 `code:1` 并换出 session_key/jwt_token。
> 本条在 **siteCode 2958** 实测 login **完全不读票**（8 种载体全同形），且新发现 **validate/v4 一次性消耗票据**。**不要把 1382 的登录结论套到 2958。**

# 前置条件

1. 完整设备头族（缺则 `/botion/api/load` 回 `-50101` 假阴性——这是本类最常见的误判）：`siteCode: 2958` / `domain: <api host>` / `platformType: 5` / `devicetype: PC_Windows` / `x-version: v7.6.14` / `appSystem: 10` / `language: zh` / `x-data-mode: json_cipher` / `x-object-id`(init.device, init.version=v7.6.7) / `timestamp` / `x-request-id` / Chrome 126 UA。
2. `captcha_id`：从页面 SDK 配置或登录 1124 响应的 `msg` 取。
3. botion SDK 的 `w` 生成实现：`hex(AES-128-CBC(明文, guid16, IV='0'*16)) + hex(RSA1024(guid))`，每发重算。
4. 站点公开静态 guest token（仅用于派生 `json_cipher` 信封密钥 `k1=md5(token+md5(token))[2:18]`，**不是会话凭据**）。

# 步骤 0 —— 取当轮挑战（fresh lot；取到后严禁 reload）

```http
GET /botion/api/load?captcha_id=<captcha_id>&challenge=<uuid4>&client_type=web&lang=zho&callback=botion_<ms>
Host: <api host>
siteCode: 2958
domain: <api host>
platformType: 5
devicetype: PC_Windows
x-version: v7.6.14
appSystem: 10
language: zh
x-data-mode: json_cipher
x-object-id: {...}
timestamp: <ms>
x-request-id: <uuid>
User-Agent: Mozilla/5.0 ... Chrome/126.0.0.0 Safari/537.36
```

实测：`HTTP 200 / 2225B`，JSONP 内 `{"status":"success","data":{"lot_number":"...","payload":"...","process_token":"...","payload_protocol":1,"pt":"1","captcha_type":"nine","nine_nums":3,"pow_detail":{"bits":0}}}`

判据：`captcha_type=nine`（九宫格点选，非滑块）、`nine_nums=3`、`pow_detail.bits=0`（无 PoW）。

# 步骤 1 —— 同 lot 内枚举 `userresponse`（84 组）

```http
POST /botion/api/verify
Content-Type: application/json
（其余头同步骤 0）

{"callback":"botion_<ms>","captcha_id":"<captcha_id>","challenge":"<uuid4>","client_type":"web",
 "lot_number":"<上一步>","payload":"<上一步>","process_token":"<上一步>","payload_protocol":"1","pt":"1",
 "w":"<hex(AES-128-CBC(明文,guid16,IV='0'*16))+hex(RSA1024(guid))>",
 "明文其余键": "逐字沿用",
 "userresponse":[[r+1,c+1],[r+1,c+1],[r+1,c+1]]}
```

- 坐标 **1 基**；按字典序枚举 `[0,1,2] → [0,1,3] → …`，共 84 组。
- 每发都必须重算 `w`。

实测：
```
i=0..82  → 200/1316B {"status":"success","data":{"result":"fail","fail_count":1..82}}
i=83 tiles(0基)=(5,7,8) → 200/2120B result=success, fail_count=82,
     seccode{captcha_id,lot_number,pass_token(64hex),gen_time,captcha_output}
```
第二轮独立 fresh lot 在第 59 发命中；把上轮命中坐标打新 lot → fail（答案随 lot 变化，不可跨 lot 复用）。

判据：`result="success"` + `seccode` 五字段齐全；无 429 / 无锁定 / lot 不轮换 / `fail_count` 不封顶。

# 步骤 2 —— 票据真实性自证（会消耗票据，注意顺序）

```http
POST /hall/api/member/geetest/validate/v4
body = {"encryptString": "<enc({account:'<合成账号>', referer:'https://<api host>/', captcha_id, lot_number, captcha_output, pass_token, gen_time, mode:1})>"}
```

真票 → `200 / 109B` 解密 `{"code":1,"msg":"返回成功","data":""}`
伪值（pass_token/captcha_output 换合成占位）→ `200 / 104B` `{"errorCode":4100405,...}`「二次验证失败」

⚠️ **validate/v4 一次性消耗票据**：同一四元组**第二次**调用即回 4100405（与伪值同档）。因此：
- 若还要用这枚票打别的端点，**不要先跑 validate/v4**；
- 或先自证，再重新枚举一枚新票（新 lot）。

# 步骤 3 —— 登录侧对照（本条的核心负面结论）

```http
POST /hall/api/member/login
（完整设备头族）
body = {"encryptString":"<enc({...正常登录字段...})>"}
```

对以下 8 发全部**逐字节同形** `200 / 94B / {"errorCode":41001126,"code":1126,"msg":"<captcha_id>"}`：
1. 新鲜真票（未消耗）放 HTTP 头 `captcha`
2. 已消耗票放 HTTP 头 `captcha`
3. 完全无票
4. 全垃圾票
5. body 五字段（captcha_id/lot_number/pass_token/gen_time/captcha_output）
6. body `geeToken`
7. body `captcha`
8. 头 + body 双载体

⇒ 该叶不读取任何验证码载体，`1126` 是无条件模板。**不要把「无票基线同形」误读为「需要票」**；也不要用它判断票据有效性。

# 失败原因对照

| 现象 | 原因 |
|---|---|
| `/botion/api/load` 回 `-50101` | 头族不全（最常见假阴性，缺 siteCode/domain/platformType/x-object-id/x-version/timestamp 等） |
| `verify` 恒 `result:fail`，fail_count 一直涨 | `userresponse` 用了 0 基坐标；或已换 lot 但仍用旧 payload/process_token |
| `validate/v4` 回 4100405 | 票据已被 validate/v4 消耗过（第二次必失败），或复用了旧 lot |
| `/member/login` 回 94B/1126 | **不是缺票** —— 该叶无条件返回此模板；换端点或换站验证 |
| 出现 429 / lot 轮换 / fail_count 封顶 | 该站已加防护，本条结论不适用 |

# 影响与边界（如实）

- 成立：答案空间仅 84 组、无尝试上限、无频控/锁定 ⇒ 验证码实现不具备防暴力语义；可零成本、零浏览器、纯 HTTP 换出**服务端认可的真实 seccode**。
- 不成立（本条订正）：`/hall/api/member/login` 的验证码门可被摘除 —— 该叶根本不读验证码载体，8 种载体全同形；未取得会话。
- 未测：并发吞吐、对其他挂该验证码的端点（注册/提现/改密）的实际影响。