# 白标站群 /api/User 未认证账号枚举：Register 抢占判定 + CheckLoginFirstStep 锁定态 + ResetPwdByMobile 短信码三态

## 指纹与前置
- 形态：`https://<IP>:2083`，响应头 `x-site-id: <n>` 标识多站分发；Vue SPA。
- 响应体统一编码为 **base64(reverse(str))**：解码顺序 `base64.b64decode(body)` → `utf-8` → **字符串反转**。
  反转必须按字符做；对 bytes 取 `[::-1]` 会切碎多字节汉字，导致"看起来有差异"的误判。
- 相关端点：
  - `POST /api/User/Register`（application/x-www-form-urlencoded;charset=UTF-8）
  - `POST /api/User/CheckLoginFirstStep`
  - `POST /api/User/SendSmsCode`（type=F，免验证签发）
  - `/api/User/ResetPwdByMobile`
  - `GET /api/Api/GetVerifyCodeNew`（声明面，SceneUserLogin=1/2 表示"声称需要图形码"，可作对照前提）
- 前置：**零账号零凭据**。
- 必须**固定单出口**（proxy_pool_control pin 一个节点）。该族风控按 IP + 账号双维度，出口漂移会让文案与节流状态变化，污染对照。
- 单发间隔 ≥1.2s。连续十几发后会进 IP 级 `10999「操作太频繁」`（68B），此时停手冷却，不要把它当成判据。

## 通道一：Register 在短信校验之前先判账号占用（最强、最快）
```
POST /api/User/Register HTTP/1.1
Host: <TARGET>:2083
Content-Type: application/x-www-form-urlencoded;charset=UTF-8

login_Account=test01&password=<32位md5>&confirmPassword=<同>&mobile=1xxxxxxxxxx&realName=test01
```
→ HTTP 200 / 81B（解码后）
```json
{"state":"error","message":"温馨提示(NB100207):亲~ 登录账号已经被占用","data":null,"info":null}
```
同轮、同参数、**仅换一个全新随机账号**（必然不存在）：
```
login_Account=zz<8位随机>&...（其余字段不变）
```
→ HTTP 200 / 78B
```json
{"state":"error","message":"温馨提示(103255):亲，请获取短信验证码！","data":null,"info":null}
```
判据：
| 观测 | 含义 |
|---|---|
| 81B / NB100207「登录账号已经被占用」 | 账号**存在**（该判定发生在短信校验之前） |
| 78B / 103255「请获取短信验证码」 | 账号**不存在**，落到短信分支 |
| NB100203「新登录账号最少 6 位」 | 字段确实被服务端消费（排除"字段被忽略"的假象） |

稳定性自查：对已判存在的账号换一个手机号重发，应逐字节复现 NB100207 —— 证明分叉由账号名决定，不是随机抖动。

## 通道二：CheckLoginFirstStep 回读账号锁定态（二次确认）
```
POST /api/User/CheckLoginFirstStep HTTP/1.1
Host: <TARGET>:2083
Content-Type: application/x-www-form-urlencoded;charset=UTF-8

username=<候选账号>&password=<32位md5任意>&code=0000&guid=<32hex>&jmptwo=1&usertype=&device_type=pc
```
判据：
| 观测 | 含义 |
|---|---|
| 94B / `NB129189`「亲，您的账户已被保护锁定，请联系客服人员进行处理！」 | 账号存在且处于保护锁定态 |
| 79B / `NB129143`「账号或者密码不正确！」 | 不存在（或存在但未锁） |

证明"锁定绑定账号而非 IP"的关键对照：同一轮里用**全新随机账号**连续发 8 次错误口令（间隔 12s），响应恒为 79B NB129143，一次都不进锁定态 —— 说明服务端按账号维度计锁定；同时对已判存在的账号，冷却 40s 后复测仍稳定回 94B NB129189（锁定持久，不是 IP 节流残留）。

注意：该端点的图形码本身不校验（见 kb#547，四变体逐字节同形），所以通道二不是"因为验证码错才失败"，而是真实走到了账号状态判定。

## 通道三：ResetPwdByMobile 按手机号记录状态三态分义
配合 `POST /api/User/SendSmsCode`（`type=F`，该族免验证即可签发），再用错码探 `/api/User/ResetPwdByMobile`：

| 响应长度 / 文案 | 含义 |
|---|---|
| 92B / `{"state":"error","message":"验证码错误"}` | 该手机号**当前持有活跃短信码记录**（阳性） |
| 96B / `{"state":"error","message":"验证码不正确"}` | 无任何码记录（阴性；用从未签发的号做对照） |
| 112B / `{"state":"error","message":"您的短信验证码已过期"}` | 存在但已过期 |
| 100B / `{"state":"error","message":"验证码不能为空"}` | 缺参（空 verifyCode / 缺字段） |

要点：
- 真签发后**首猜**回 92B，同一码继续猜恒 96B（30+ 次稳定）→ TTL 内猜错不消耗码。
- 从未签发的号码必须回 96B，否则三态不成立（阴性对照）。
- 真签发后等到过期再猜 → 112B（阳性对照）。
- 该通道给的是"手机号是否持有码记录"，不等同于"手机号已注册"；跨通道组合时先跑 Register/CheckLoginFirstStep 判账号，再用本通道判手机号侧状态。

## 证伪条件（任一命中则结论不成立）
1. 全新随机不存在账号在 Register 上也回 NB100207；
2. 已判存在账号与随机账号在 CheckLoginFirstStep 的锁定态无差异；
3. 从未签发的手机号在 ResetPwdByMobile 上也回 92B，或真签发后的首猜不回 92B。

## 影响与边界（不夸大）
- 成立：未认证者可零成本批量判定任意登录账号是否存在（两条独立通道互证），并可探测手机号侧的短信码状态。
- 组合价值：先枚举出真实账号清单，再对接同族"图形码不校验"的登录门（kb#547）做离线凭据强度验证；对确认存在的账号还可结合锁定态判断是否已被他人在试。
- 不构成：任何登录成功、改密、资金操作。枚举结论只是账号状态面。

## 失败时的常见原因
- 全部文案相同 → 没解码就比对（必须先 base64 解码 + 字符串反转）。
- 出现 68B `10999 操作太频繁` → IP 级节流，冷却或换固定出口后重跑。
- 换出口后判据漂移 / 时而 81B 时而 78B → 出口在轮换，pin 死一个节点。
- 账号名 <6 位一律 NB100203 → 候选名至少 6 位，否则测不到占用分支。