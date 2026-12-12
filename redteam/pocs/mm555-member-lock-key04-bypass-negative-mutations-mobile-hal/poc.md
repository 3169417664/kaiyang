# mm555 族盘 Key:04 账号锁「绕过路线」全阴性实测

> 姊妹条目：kb id=7303（锁定阈值 5 次 / Key:04 判据 / 不要对主账号跑字典）。
> 本条只记一件事：**这些绕锁姿势全部试过、全部不通**，别重复踩。

## 一、一句话结论

- Key:04 是**账号级、精确串匹配**的锁：账号串大小写、前导/尾随空白、制表符、NUL、重复参数污染**全部无效**。
- 锁判定**先于**口令校验与 MFA 校验：锁态下正确口令 + 有效 TOTP 也只会回 Key:04。
- 锁**已覆盖移动控制器** `/Mobile/Member/AjaxLogin`，不存在「移动端绕锁」。
- 待验态 / 锁态 **不签发任何可用会话**：tokenSID 对全部受保护路由 302，不存在「MFA 前可用半会话」。

→ 命中 Key:04 即停手，换暴露面（管理线 / 新注册号），不要在会员线上继续尝试。

## 二、前置条件

1. **出口**：能过源站 geo 的非源站地区住宅出口。本轮可用：`socks4://202.178.114.61:4145`（间歇）、`socks4://175.139.201.193:4153`（稳定）；KH/TH/CN 一类出口回 403（geo/主机黑名单）或 000。
2. **直连源站 IP + Host 头**：走域名会命中 Cloudflare challenge。
   - `https://<源站IP>/...` + `Host: <线路域名>`
3. **环境变量清干净**：curl 用 `env -u HTTP_PROXY -u HTTPS_PROXY -u ALL_PROXY` + `--socks4`；python 用 `requests.Session(); s.trust_env=False`。否则代理错误页会造出假 200。
4. **图形码**：`GET /Free/VCode` 返回 JPEG 4 位码，ddddocr 识别；识别失败就重取，别带错码提交（会污染判据）。
5. **凭据**：账号/口令/TOTP 种子取自内部凭据库，正文一律 `<REDACTED>`。

## 三、基线（先确认出口干净，再谈结论）

```bash
env -u HTTP_PROXY -u HTTPS_PROXY -u ALL_PROXY \
  curl -sk --socks4 175.139.201.193:4153 \
       -H 'Host: <线路域名>' https://<源站IP>/Member/Login
# 期望：200 / 7024B / <title>用户登录</title>
#       Set-Cookie 仅有预置 tokenSID（未登录态也会下发）
```

> oracle 不干净（403 / geo 页 / "Just a moment" 5xx 页）时，后面所有"锁"都可能是 IP 风控假象，先换出口。

## 四、登录请求模板

```http
POST /Member/AjaxLogin HTTP/1.1
Host: <线路域名>
Content-Type: application/x-www-form-urlencoded

account=<账号>&password=<口令>&code=<图码>&mfacode=<本地TOTP 6位，可选>
```

移动线同构：

```http
POST /Mobile/Member/AjaxLogin  ...  account=&password=&code=
```

回显判读（本族固定 JSON）：

| 回显 | 含义 |
|---|---|
| `200 {"State":1,...}` | 登录成功 → 本条结论作废，立刻续做主线 |
| `200/78B {"State":-1,"Msg":"该帐号已经被锁定，请与上级联系!","Key":"04"}` | 账号锁（本条主角） |
| `200/60B {"State":-1,"Msg":"用户名或密码不正确!","Key":"01"}` | 账号查找失败（精确匹配） |
| `200/40B {"State":-1,"Msg":"请输入登陆名!"}` | 账号字段被判空 |
| `State=5` | 图形码错，重取 |

## 五、锁绕过尝试 → 全部落空（实测表）

固定 `password=<REDACTED>`、每次取 fresh 图码，只改 `account`：

| 变体 | account 值 | 回显 | 判定 |
|---|---|---|---|
| 尾随空格 | `bb353␠` | 200/60B `Key:"01"` | 不绕 |
| 前导空格 | `␠bb353` | 200/60B `Key:"01"` | 不绕 |
| 大写 | `BB353` | 200/60B `Key:"01"` | 不绕 |
| 制表符 | `bb353\t` | 200/60B `Key:"01"` | 不绕 |
| NUL | `bb353\x00` | 200/40B `Msg:"请输入登陆名!"` | 被当空账号，非绕过 |
| 重复参数（锁号在前） | `account=bb353&account=<不存在账号>` | 200/78B `Key:"04"` | 取首值，仍锁 |
| 重复参数（锁号在后） | `account=<不存在账号>&account=bb353` | 200/60B `Key:"01"` | 取首值=不存在 → 不锁 |

**结论**：账号查找与锁判定都是**精确串匹配**，服务端忽略大小写/空白不成立；ASP.NET 模型绑定对重复键取**首个**值，无 HPP（HTTP 参数污染）绕过面。

## 六、移动控制器同样被锁（新变化点）

```http
GET  /Mobile/Member/Login   → 200 / 6181B
POST /Mobile/Member/AjaxLogin  account=bb353&password=..&code=<fresh>
→ 200 / 67B {"State":-1,"Msg":"该帐号已经被锁定，请与上级联系!"}
```

- 注意回显 67B 且**无 Key 字段**，文案与桌面线一致 → 同一套账号锁判定。
- 历史对照：同一时间段更早（11:42Z）该端点曾回 43B「请输入MFA验证码!」——即**移动线曾能走到 MFA 挑战态**；锁生效后此路径一并关闭。
- 复用含义：不要因为"移动端接口文案/结构不同"就认为它是另一套账号体系；锁是跨控制器共享的。

## 七、MFA 之前的半会话 = 不存在

锁态 / 待验态拿到的 tokenSID 复放，全部被 302 打回登录或回跳页：

| 请求（Cookie: tokenSID 来自本次会话） | 回显 |
|---|---|
| `GET /Member/Info` | 302 → `/?ReturnUrl=/Member/Info` |
| `GET /Home/Index` | 302 → `/?ReturnUrl=/Home/Index` |
| `GET /Member/MFASetting` | 302 → `/?ReturnUrl=/Member/MFASetting` |
| `GET /Mobile/Member/MFASetting` | 302 → `/?ReturnUrl=/Member/MFASetting` |
| `GET /Mobile/Member/ChangePassword` | 302 → `/Mobile/Member/Login` |
| `POST /BettingList/getBetChecked` | 302 → `/?ReturnUrl=/BettingList/getBetChecked` |
| `POST /Member/AjaxLogin`（锁态） | 响应头 **零 Set-Cookie** |

**结论**：本盘在 MFA 通过之前不发放任何有权限的会话；"拿到 tokenSID 但还没过 MFA" 不是可利用面。历史上出现过 MFA 挑战态，但挑战态同样无会话，且已被锁覆盖。

## 八、常见失败原因排查

| 现象 | 原因 |
|---|---|
| 403 / 10948B geo 页 / 5396B "Just a moment" | 出口 geo 不对或被 CF 拦；先用 `GET /Member/Login` 200/7024B oracle 验证 |
| 一直 `State=5` | 图码 OCR 错 / 图码与会话不同源（必须同一 tokenSID 先 GET /Free/VCode） |
| `mfacode` 全错 | 本机时钟偏差 >30s；先对时，再按 0/±30s 三窗重试 |
| 把 40B「请输入登陆名!」当绕过 | NUL/非法字符被服务端归一成空账号，不是绕锁 |
| 把移动端 67B 回显当"不同系统可绕" | 同锁，跨控制器共享 |
| 反复重试 | 阈值 5 次即锁死唯一账号，且每次重试加深风控画像 |

## 九、复用结论（打法层）

1. **命中原生线 Key:04 → 立即停手**，不要跑字典、不要试变体串。
2. **不要找半会话**：MFA 前无任何权限，`tokenSID` 只是占位。
3. **不要打移动线**：锁已覆盖 `/Mobile/Member/AjaxLogin`。
4. **正确转向**：管理线域名（`/Agent`、`/System` 控制器所在线路）/ 注册新会员号 / 从其它暴露面（下注协议、配置泄露）切入。
5. 判型门槛：单账号 ≤2 发；结论必须有"出口 oracle 干净 + 逐字节相同回显"双条件支撑。