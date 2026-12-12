# /hall/api/member/user/security/verifyWithdrawPass 空实现 fail-open（旧提现口令校验唯一托付该叶）

## 0. 前置 / 通道
- 目标形态：同族博彩站群 `/hall/api` Go 微服务（member-center-v2 security 组）。
- 凭据：**零账号零 Cookie 即可**——`token` 头【整字段删除】（填随机假 token 反而被网关 410099 拦）；或使用站点公开下发的静态 guest token（仅用于派生信封密钥，不作身份）。
- 必须直连：`requests(trust_env=False)` / `curl --noproxy '*'`（该族域名走平台代理常 TLS 失败或改写密文 = 头号假阴性）。
- 只打同后端 **api_domain** 的 `/hall/api/*`（真叶响应带 `X-Env-Go-Biz-Member-Center-V2: 0`）；打主站前端域只会回 SPA 404/310B。
- 红线：只用明显合成串作口令占位，不提交真实口令、不触发任何改密写叶。

## 1. 派生信封密钥
1. 匿名取静态 guest token：
```
POST /hall/api/gohal/getSysInfo?siteCode=<sc>&os_type=4
头：siteCode:<sc> / domain:<main_domain> / platformType:5 / x-data-mode: plain
体：{}
→ 200，data.token（站点静态、公开下发、可随时重取）
```
2. 密钥派生：
```
k1 = md5(token + md5(token).hexdigest())[2:18]      # 16 个 hex 字符直接当 16 字节 AES key
IV = "5421698523412578"
```
会话态（若用自建账号）改用 `k2 = md5(session_key + uid)[:16]`（部分站用 username）。

3. 两种信封：
- `chipher`：AES-128-CBC / **ZeroPadding** / 裸 base64 body；`Content-Type: text/plain`；`x-data-mode: chipher`；头族 siteCode / domain / platformType:5 / x-version / x-request-id。
- `json_cipher`：AES-128-CBC / **PKCS7**，body `{"encryptString":"<base64>"}`；`Content-Type: application/json`；`x-data-mode: json_cipher`。
- 解密时 ZeroPadding 必须剥 `\x00`（只 `rstrip("\\x00")` 不够会漏判成 None）。

## 2. 主请求
```
POST /hall/api/member/user/security/verifyWithdrawPass HTTP/2
Host: <api_domain>
siteCode: <sc>
domain: <main_domain>
platformType: 5
x-data-mode: chipher
Content-Type: text/plain
x-version: <站点版本，如 7.6.14>
x-request-id: <uuid>
（token 头整字段不发）

body = base64(AES-128-CBC/ZeroPadding({"withdrawPass":"<明显合成串>"}))
```
期望：`HTTP 200 / 109B（密文长）` → 解密明文
```
{"code":1,"msg":"返回成功","time":<ts>}
```
响应头 `X-Env-Go-Biz-Member-Center-V2: 0`。无任何 4xxxx 错误码。

## 3. 八形态零梯度矩阵（判据核心，缺一则可能误判为「字段名错/类型错」）
对同一叶只改 body 形态（其余头一致），逐一记录密文长度 + 解密后 code：

| # | 形态 | 期望 |
|---|---|---|
| 1 | `{}` 空体 | 200/109B code:1 |
| 2 | `{"withdrawPass":"A"*40}` 超长 | 200/109B code:1 |
| 3 | `null` | 200/109B code:1 |
| 4 | `123456`（整数） | 200/109B code:1 |
| 5 | `{"withdraw_pass":"000000"}` 错字段名 | 200/109B code:1 |
| 6 | `{"withdrawPass":"000000","secondVerify":{"type":6}}` | 200/109B code:1 |
| 7 | 携带合法 guest token | 200/109B code:1 |
| 8 | token 头整字段删除 | 200/109B code:1 |

8/8 全 200/109B，归一 `time` 后逐字节同形；chipher 档 88B 同形。**零梯度 = 既非字段名错、也非类型错、也非身份门短路，而是 handler 空实现。**

## 4. 真阳性对照（必做，否则无法区分「统一兜底」与「空实现」）
同一会话、同一错误口令、同一秒内：
```
POST /hall/api/finance/certify/verifyWithdrawalPasswordV2
头：siteCode / x-data-mode: json_cipher / Content-Type: application/json / token: <guest 或自建会话>
body = {"encryptString":"<base64(AES-128-CBC/PKCS7({"withdrawalPassword":"<同一明显合成串>","addWithdrawAccountType":15}))>"}
```
期望：`200 / 96B`
```
{"errorCode":4105423,"code":423,"msg":"提现密码错误，请重新输入"}
```
→ 证明服务端框架具备真实口令比对能力，上文 `code:1` 是空实现而非统一兜底。

阴性对照：`POST /hall/api/member/user/qaRnd<8hex>` → `404 / 9B "Not Found"`，无任何 `x-env-*` 头 → 200 业务信封均来自真实注册 handler，不是网关通配伪造 200。

## 5. 前端静态证据（漏洞为何成立）
读登录/注册入口 chunk（如 `…/js/0_EntryLoginRegisterChunk.<hash>.js`）：
- `E4 = e=>Y.request({...e, method:"POST", url:"/api/member/user/security/verifyWithdrawPass"}, ...)`
- `P4 = ...url:"/api/member/user/security/modifyWithdrawPass"`
- 组件 `Hve()`：`apiVerify` 的 `i()` 只做 `await E4({data:o})`；`apiModify` 为
  `n.isVerifyStage || (await i(), o.withdraw_pass=f.withdrawPass, ...)` 然后 `await P4({data:{withdraw_pass, secondVerify:Oa(f,Go)}})`
⇒ 「改提现密码必须先验旧提现密码」这条两步流程的**第一步在服务端被结构性抹除**，唯一真实因子退化为 `secondVerify` 内的登录口令（type=6）。

## 6. 影响边界（不夸大，定 low 的依据）
- 该 `code:1` **不铸票据、不置会话 flag**，不被下游资金写面采信。
- `POST /hall/api/finance/certify/cashV3` 在调用该叶前后用逐字节相同 body 复打：三次均 `200 / 98B {"errorCode":41050,"code":0,"msg":"试玩账号无权限，请联系客服！"}`。
- 本站 `modifyWithdrawPass` 对 5 种 `secondVerify` 形态一律 `200 / 74B code:2006`，未观测到改密生效。
⇒ 结论：可控实「敏感操作前置校验缺失（fail-open）」，**不能升级为资金门绕过或账号接管**。
- 若同族其他站点 `modifyWithdrawPass` 接受 `secondVerify.type=6 + loginPass`（kb#629 / kb#787），则本 fail-open 不额外扩大攻击面（登录口令已知即可），仍需按站点单独实测。

## 7. 常见失败模式
| 现象 | 原因 |
|---|---|
| 解密乱码 / None | 未剥 ZeroPadding；或 key 派生错（guest 用 k1，会话用 k2=md5(session_key+uid)[:16]） |
| 恒 74B/2006 或 410099 | 信道错（用了 PKCS7/plain）或填了假 token 头（应整字段删除） |
| 打主站域回 SPA 404/310B | 打错域，要找 api_domain |
| 长度 88B vs 109B | 站点/版本差异；判据看解密后的 code，不看长度 |
| 恒 200 但 code 不是 1 | 站点版本可能真的实现了校验 → 立刻用 §4 的 423 正对照复测，确认是否已修复 |

## 8. 与既有条目的关系
- **kb#615（negative，siteCode 1932）**：已在「member/user 忘却密码链负面情报」中记录本叶 **88B/code:1 四形态**空实现，并提醒「勿再当验证 withdraw_pass 的门或 key 来源」。本条是跨站（siteCode 2958）扩展 + 八形态零梯度 + 真实校验叶 423 正对照 + 前端组件「改密流程唯一托付」的静态证据 + 影响边界；**端点行为本身不新，新增事实是写流程依赖关系**，两条应合并阅读。
- **kb#629 / kb#787**：`modifyWithdrawPass` 的真口径（`secondVerify.type=6` + `loginPass` 才生效），本条不重复。

## 9. 证据落盘
task#246 / finding_id=4052：动态证据沿用 fact 124012（本轮 0 发包复核）；静态证据 `tasks/246/i120973/js/0_EntryLoginRegisterChunk.P0mYQu0a.js`。全程 `requests trust_env=False` 直连，平台录制代理未捕获该 host，故无 traffic 快照；证据以状态行 / 字节数 / sha16 / 落盘 JSON 为准。