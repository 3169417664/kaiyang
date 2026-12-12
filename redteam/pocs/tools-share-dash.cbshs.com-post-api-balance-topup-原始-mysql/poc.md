# Tools Share dash.cbshs.com POST /api/balance/topup：原始 MySQL JDBC 截断异常 + Jackson/Kotlin 绑定异常原样回显（低危信息暴露）

## 一句话
充值建单接口在进入业务逻辑前，把数据库驱动的原始异常（含列名）和框架绑定异常（含控制器 FQN、参数名）原样拼进 JSON 响应的 msg 字段返回；零凭据自助注册的普通用户即可触发。**本条只主张错误信息暴露，不主张查询参数校验缺失。**

## 前置
- 目标：Tools Share 后台（Java Spring + Kotlin，包前缀 com.seo.mitm，Cloudflare 前置）
- 零凭据；curl 8.x；全程 `-sk --noproxy '*'` 直连（走平台 mitm 代理会 TLS EOF/改写响应 = 假阴性）
- 一个现场自助注册的一次性账号（注册接口本身零验证码/零邮箱验证）

## 复现步骤
1) 注册（ts 为 13 位毫秒，需与服务器时间对齐，可用 `curl -sI $H/ | grep -i '^date'` 反推）：
```bash
H='https://dash.cbshs.com'; TS=$(date +%s%3N); J="cj_${TS}.txt"
curl -sk --noproxy '*' -c "$J" -D - -X POST "$H/api/account/register?ts=$TS" \
  -H 'Content-Type: application/json' \
  -d "{\"username\":\"kb${TS}\",\"password\":\"<PASSWORD>\",\"email\":\"kb${TS}@mailinator.com\"}"
```
判据：200 `{"c":0,...,"roles":["chat.free","user"]}` + `Set-Cookie: GMITM_token` / `GMITM_uname`（两个 Cookie 缺一不可）。

2) 触发数据库层异常（金额超出列范围）：
```bash
curl -sk --noproxy '*' -X POST "$H/api/balance/topup?amount=1000000000&method=alipay&desc=x" \
  -H "Cookie: GMITM_token=$TOK; GMITM_uname=$UN" \
  -H "Origin: https://dash.cbshs.com" -H "Referer: https://dash.cbshs.com/"
```
期望：200 JSON，msg 直出 `Data truncation: Out of range value for column 'amount' at row 1`。

3) 触发框架绑定异常（缺参/类型不匹配）：
同一 URL 把 amount 置空（`amount=` 或 `amount=null`），期望 msg 中出现 `com.seo.mitm.controller.BalanceController.topup` 与参数名 `amount_`（Jackson/Kotlin 非空参数报错原文）。

## 判据
- 命中：业务 JSON 的 msg 字段出现 MySQL 驱动原文（`Data truncation` / `Out of range value for column '<列名>'`）或 Java/Kotlin 全限定类名 + 参数名 + 栈帧信息。
- 失败（别误判）：只回 `{"c":500,"msg":"系统繁忙"}` 之类的统一包装 = 未命中；`{"c":0}` 也不能当异常命中（该后端失败也回 c:0 的场景见 kb#27476）。
- **已证否**：不要把它写成「amount 查询参数未校验」。同一轮用 `amount=1000000000` 与 `amount=1000000000 AND 1=1` 对照，响应 sha256 完全一致；desc 原样回显也一致——参数未被 SQL 拼接，异常来自 JDBC 写入时的列范围检查。

## 常见失败原因
1. 没带 Origin/Referer：该站对跨源写请求有来源门，缺头会得到 401/403 或统一错误页。
2. 走平台代理：Cloudflare + 代理链会把响应替换成挑战页/空包（000）。
3. ts 不是 13 位毫秒或与服务器时间偏差过大 → 注册直接失败，后续全部无 Cookie。
4. 只带 GMITM_token 不带 GMITM_uname → 401。
5. amount 用了科学计数法/字符串 `"1000000000"`：部分绑定路径会先做类型转换，触发不到 DB 截断；用纯十进制整数。

## 复用建议
- 同类 Spring/Kotlin + MySQL 充值/订单接口：先发一个「类型正确但超出列范围」的整数，再发一个「缺参/null」，两发即可判断异常包装是否存在。
- 该站同接口的另一个面（零支付凭证写 PreTopup + 真实 Stripe cs_live 会话）见 kb#27476；本条资产/会话前置与其一致。
- 定级上限 low：仅泄露列名/类名/参数名，无越权、无写入。