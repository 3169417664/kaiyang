# Praxis Cashier 客户端控制面实测（thrill1111 商户, 2026-11-14 i2764）

## 会话获取（thrill 侧，KB 5181 契约）
- POST /fiat/v1/players/self/withdrawals {amount,currency} → 201 {id}
- POST /fiat/v1/players/self/withdrawals/{id} {otp:"000000",uiTheme:"DARK"} → 200 {authToken(32hex), id, url(cashier)}
- 存款镜像 POST /fiat/v1/players/self/deposits {amount,currency} → 201 一步直返 {authToken,id,url}
- confirm 体注入 amount:999999/currency:EUR/balance:1000000 → 200 但被静默丢弃：会话 currency 仍 USD、amount 仍 null、钱包仍 0E-18（Spring DTO 丢弃，Praxis 订单金额/币种 init 时服务端锁定）

## Cashier 会话面（api-terminal.securedepositform.com）
- GraphQL: POST https://api-terminal.securedepositform.com/graphql
- 鉴权 = Authorization 头，两种等价 bearer：cashier url 的 urlToken（长 base64 URL 编码）与 confirm 返回的 32hex authToken —— 同一会话双凭证；伪 32hex → FORBIDDEN
- Query 面（Get_initial_data_panoramic 文档实测）：translations, session_information, application_configuration, ui_presets, customer, last_transaction, promocode_options, payment_method_groups(format,sort,decline_recovery_type), first_gateway_details, available_currencies, payment_method_details；introspection 禁用（INTROSPECTION_DISABLED）；Get_initial_data_panoramic 只是 operationName 别名非 schema 字段
- session_information 关键字段：balance/cid/order_id(Praxis 侧独立 UUID，与 thrill 单 id 不同)/transaction_type(pay-out|pay-in)/intents/submit_action/communication_token/session_duration(密文blob)/valid_domains
- Mutation 面：未枚举成功。React 主包 obfuscator string-array 级混淆（\u\x 解码后仍 0 命中），introspection 禁、Apollo suggestion 对编辑距离>2 输入沉默、本商户 US+USD pay-in/pay-out 均 NO METHODS AVAILABLE（服务端过滤）→ UI 到不了提交步，动态 hook fetch/XHR 全程只捕获 Get_initial_data_panoramic 一个请求

## 关键实测结论（客户端伪造点 = 无）
1. cashier 会话可重放：二次 GET /cashier/<urlToken> 200 + GraphQL 仍活（窗口期内无一次性消耗）；thrill 侧 confirm 才是一次性（二次 400 failed_praxis_response_status，同场景历史上也见过 404 not_found_praxis_order）
2. submit_action（https://compute.securedepositform.com/return/<urlToken>）直接 GET/POST 伪造 {status:approved,...} → 500 "Something went wrong while getting you back to your account page."，会话状态零推进 —— 需 Praxis 侧真实完成交易上下文
3. init↔confirm 绑定强：GraphQL 会话完全由 Authorization 决定；A 凭证只见 A 会话；B 壳页带 A 头渲染的仍是 B 的 urlToken（壳内容由 urlToken 决定）；无跨单/跨会话泄露
4. cashier urlToken/短 authToken 是无账号绑定的 bearer 凭证：拿到 URL 即可操作该会话（低危泄露面：Referer/访问日志）；壳页 GET 只需 Referer thrill1111.com（validate_domain=true）
5. pay-out 推进的服务端校验链：init(wallet+KYC L1+币种白名单+金额) → confirm(一次性+otp 任意 6 位+双凭证签发) → cashier 会话(bearer 鉴权) → 方法可用性(服务端按商户配置+位置+余额过滤, 本商户 US+USD 全空) → 提交(mutation 服务端裁决) → submit_action(需真实交易上下文)

## 证伪条件
若在可用支付方法的商户会话里枚举出 pay-out 提交类 mutation 且服务端不校验会话内金额/状态，或 submit_action 带特定参数集接受伪造结果，则"无客户端伪造点"结论作废。

## 产物
/opt/artex/data/tasks/21/i2764/{resession.log, sessions.json, probe_fields.py, gql_field_probe.json, pw_hook.py, pw_requests.json, deposit_probe.py, deposit_gql_cap.json, core_tests.py, core_tests.log, inject_tests.py, inject_tests.log, suggest_enum.py, main_decoded.js}