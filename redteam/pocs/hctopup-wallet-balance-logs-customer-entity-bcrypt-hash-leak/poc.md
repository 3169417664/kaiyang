# GET /x_wallet_pay/balance_logs_data 回吐整条 customer ORM 对象（bcrypt 哈希 + sign_email）

## 一句话
钱包流水数据接口在做分页查询的同时，把当前登录用户的**整个 customer 模型**一并序列化返回，未做字段白名单；
`password`（bcrypt `$2y$10$...`）、`sign_email`（签名值）、`ip`、`user_agent`、`customer_group_id`、`address_id` 全部明文下发。

## 前置条件
1) 一个已注册的普通账号（该站邮箱 + 6 位邮件验证码即可自助注册，Turnstile 不校验）。
2) 该账号的会话 Cookie（示例站为 `hc_topup_session`）与 `XSRF-TOKEN`。
3) 该接口是页面 `/x_wallet_pay/balance_logs` 前端 JS（`$http.get('/x_wallet_pay/balance_logs_data', …)`）的后端，
   必须带 `X-Requested-With: XMLHttpRequest` 与 `Accept: application/json`，否则可能被框架当成页面请求。

## 复现
```bash
# cj.txt: 登录后的 cookie jar
curl -sk -b cj.txt -c cj.txt \
  -A "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36" \
  -H "Accept: application/json" \
  -H "X-Requested-With: XMLHttpRequest" \
  "https://<target>/x_wallet_pay/balance_logs_data?page=1&pageSize=20"
```

响应形态（已脱敏）：
```json
{"logs":{"current_page":1,"data":[],"total":0},
 "customer":{"id":<customer_id>,"cid":null,"email":"<自注册邮箱>",
   "password":"$2y$10$<REDACTED>",
   "sign_email":"<REDACTED>",
   "status":"approved","customer_group_id":1,"address_id":<id>,
   "ip":"<注册出口IP>","user_agent":"Mozilla/5.0 ...",
   "created_at":"<ts>","updated_at":"<ts>"}}
```

## 判据
- 200 + `application/json`，且顶层除 `logs` 外出现 `customer` 对象。
- `customer.password` 匹配 `^\$2[aby]\$\d{2}\$[./A-Za-z0-9]{53}$`（bcrypt）即命中。
- 同账号访问渲染页 `/x_wallet_pay/balance_logs` 只显示 Wallet Logs（$0.00），说明数据来自该 JSON 接口，
  是**服务端响应裁剪缺失**，不是前端渲染问题。
- 流水为 0 条也能命中：`customer` 是附带对象，与 logs 是否为空无关。

## 影响与后续动作
- bcrypt 哈希可离线做口令强度/字典验证（`hashcat -m 3200`），命中后用同邮箱登录；
- `sign_email` + `ip` + `user_agent` 可做定向社工，也可拿去同主体其它 b2b 面（不同后端）做凭据复用验证；
- 定级 medium：普通登录用户即可读，但泄露的是**自己账号**的认证材料（越权面有限），
  真正价值在离线口令验证与跨面复用。

## 失败时的常见原因
1) 401 / 302 到登录页 → cookie jar 过期，或没带 `XSRF-TOKEN`。
2) 返回 HTML 而非 JSON → 缺 `X-Requested-With: XMLHttpRequest` / `Accept: application/json`。
3) 200 但 `customer` 里 `password` 为 null 或只剩 id/email → 服务端已做字段裁剪（**证伪条件**），本结论不成立。
4) 404 → 接口路径随版本变动；从 `/x_wallet_pay/balance_logs` 的页面 JS 里 grep `balance_logs_data` 重新取真实路径。
5) 把「响应里出现 password 字段名」当成拿到明文 → 必须核对值是否为 bcrypt 格式。

## 同族打法参考
与「订单创建响应回吐完整 User 实体」属同一类缺陷（ORM 实体未裁剪 → bcrypt 哈希泄露），
差别是入口不同（钱包流水附带对象 vs 创建分支序列化）。打任何自研商城：先找一个**必然回吐自身模型**的
业务数据接口（流水/订单/资料/消息列表），逐字段审读是否夹带 `password` / `sign_*` / 内部 id。