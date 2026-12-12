# new-api GET /api/user/groups 匿名分组表：可利用性边界（实测定论）

## 命中
```bash
# 双入口同形，零凭据，--noproxy '*' 直连
curl -sS --noproxy '*' -m 15 -o b1.json -w "%{http_code} %{size_download}\n" \
  http://<IP>:<PORT>/api/user/groups
curl -sSk --noproxy '*' -m 15 -o b2.json -w "%{http_code} %{size_download}\n" \
  https://<DOMAIN>/api/user/groups
md5sum b1.json b2.json    # 实测 200 1925B md5=b14dd284e02a7d25baa20955cda45eff
```
响应形如 `{"data":{"A-Claude":{"desc":"Azure+AWS-Claude","ratio":3},...,"原价Gemini":{"desc":"原价Gemini","ratio":7}},"success":true}`，37 组，单组仅 `desc`/`ratio`。

## 四态对照（判定这是漏挂而非全站放行）
| 请求 | 期望 |
|---|---|
| GET /api/user/self | 401 / 91B `AUTH_UNAUTHORIZED`（鉴权基线） |
| GET /api/pricing | 401 / 91B（同前缀兄弟路由鉴权在位） |
| POST /api/user/groups | 404 `Invalid URL`（方法级未注册，排除通配伪装） |
| GET /api/zz<rand> | 404 `Invalid URL`（未注册基线） |

## 升级面（全部阴性，别重复试）
- 带 `Authorization: Bearer <任意>` + `New-Api-User: 1` ⇒ 响应 md5 与匿名逐字节相同（handler 不读身份，源码 `GetUserGroup(0)` 空组分支返回全局副本）
- `X-New-Api-User: 1` / `New-Api-User: 1` ⇒ /api/user/self、/api/user/topup、/api/user/self/groups 全 401
- 空 `Authorization: Bearer ` + `Cookie: session=` ⇒ 401
- `POST /api/user/register` ⇒ "New user registration has been disabled by administrator"（register_enabled=false 时无法自建账号）
- 资金族：`/api/user/pay`、`/api/user/stripe/pay`、`/api/user/amount`、`/api/user/topup`、`/api/user/topup/complete` ⇒ 全 401/91B；`/api/user/withdraw` ⇒ 404
- 回调族：`POST /api/stripe/webhook` ⇒ 403/0B（`isStripeWebhookEnabled()` 要求 compliance+secret+price 三项非空）；`GET/POST /api/user/epay/notify` ⇒ 200/4B `fail`（`GetEpayClient()==nil`）
- relay：`GET /v1/models` 无 token ⇒ 401/124B `Invalid token`

## 结论口径
该端点是**纯竞争情报**（上游线路结构 + 加价倍数），不含身份/额度/凭据，无写面，不可作为资金下发链路的入口。报告定 low，按"客观成立但无实际可利用性"收口，禁止外推成鉴权绕过。

## 证伪条件
若响应出现 `desc`/`ratio` 之外的字段，或带 token 时返回与匿名不同的 per-user 分组集，或该路径接受写方法 —— 上述结论即被推翻。