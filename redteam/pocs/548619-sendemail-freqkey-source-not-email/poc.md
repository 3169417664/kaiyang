# 548619.me sendEmail 频控键纠正：来源维度而非 email（C0037/C0038 双层风控）

## 结论（推翻 kb#27316 的核心推论）
`POST /d/auth/member/sendEmail` 免登录受理成立（200/83B `{"code":"200","msg":"操作成功","data":1.5}`），
但 **「频控按 email 维度、换任意 email 即绕开 C0037」是错的**。
冷却键在**来源侧（IP/设备/网关）**，且双层：C0037（限速）→ C0038（来源级风控前置，连参数校验都不再执行）。

## 关键实验（单变量，一轮内连发，全用保留域 example.invalid）
| # | email | 结果 |
|---|---|---|
| T1 | s<ts>_a@example.invalid（全新） | 200 操作成功 / 83B |
| T2 | s<ts>_b@example.invalid（全新） | C0037 请求过于频繁 / 75B |
| T3 | s<ts>_c@example.invalid（全新） | C0037 / 75B |
| T4 | 历史成功过的旧邮箱 | C0037 / 75B |

若键=email，T2/T3 必为 200。→ 键=来源。
同批对 ALB 两个源站 IP（43.198.149.137 / 95.40.157.172）用全新邮箱亦 C0037 ⇒ 限速在共享后端。

继续施压升级：`{"code":"C0038","msg":"当前网络存在风险，为了您的账号安全请稍后再试或联系客服"}`（120B），
此时连 `{"email":"not-an-email"}`（正常应回 C0001 参数错误:email）也被 C0038 前置拦下 ⇒ C0038 位于参数校验之前。

## 冷却窗口与配额
静置 **300s** 后：换全新设备头 + 全新保留域邮箱 → 200 操作成功；再间隔 30s 换 ALB 源站 IP 发另一全新邮箱 → 200。
→ 时间窗口型冷却（~300s 量级），窗口内首发生效、其余 C0037。**单源配额 ≈ 1 封/5 分钟**，无法规模化轰炸。

## 重要坑：403 不是 IP 封禁，是短 UA 触发 WAF
用 `User-Agent: Mozilla/5.0` 发 13 发全部 `403 Forbidden` / 118B nginx 原生页（sha256 前缀 58bf2215b395dcac）；
同一出口 IP 换成完整浏览器 UA（`Mozilla/5.0 (Windows NT 10.0; Win64; x64) ... Chrome/130.0.0.0`）后**立即恢复 200**。
→ 历史 s6 那批 403 与「换邮箱绕过未取正面证据」的悬案，成因是 UA 被边缘规则拦，不是出口被封。
**做本族探测必须带完整浏览器 UA，否则全是假阴性。**

## 消费端（决定能否升级）
- `/d/auth/member/` 下 bindEmail/emailBind/bindMail/updateEmail/changeEmail/verifyEmail/resetPassword/resetPwd/
  findPassword/forgetPassword/retrievePassword/modifyPassword/resetLoginPassword/loginByEmail/refreshToken/
  setWithdrawPassword 全部 `C0011 Forbidden operation`（79B）＝无路由。
- `/d/frontend/member/member/bindEmail` 真实存在但：无 token→C0026；空体→C0001；伪造 code→**M1141 验证码错误!**（校验在位）。
- 前端 bundle 中 sendEmail 只有调用封装（`mO()`/`uO()`），无消费流。
⇒ 本叶无法接成改密/改绑/邮箱登录接管链，也接不上资金链路。定级 low。

## 复测方法（若要重开注入面）
新冷却窗口 + 全新出口，单变量逐发（间隔 ≥ 窗口长度），payload 依次：
`\r\nBcc:` / `\nBcc:` / 逗号多收件人 / memberId=自建id 与不存在 id。
验证标志：出现 `C0001 参数错误:<field>` 之外的字段级回显，或 email 含 CRLF 时响应异常。