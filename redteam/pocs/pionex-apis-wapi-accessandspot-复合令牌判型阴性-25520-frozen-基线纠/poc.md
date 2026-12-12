# Pionex /apis/wapi AccessAndSpot 判型（2026-11-12, intent 25610）

信道：https://br.pionex.com:443 + 显式 `Host: www.pionex.com`（CloudFront→APISIX 3.13.0→Envoy→Go），匿名只读。

## 判型表（每档 1 发，2.6s 间隔）
`/apis/wapi/v1/balances/`
- 无 Authorization → 401 / 95B / sha16 cbb5284e / 40101630 "missing access token"
- `Bearer zzqfake0123` → 401 / 93B / 507ea05b / 40101630 "missing spot token"   ← 确认两段式
- `Bearer a|b` → 401 / 95B / 2659d7e6 / **40101631** "unauthorized request"
- `Bearer <alg=none JWT>|<spot>` / `Bearer <fake>|<alg=none JWT>` / `Bearer |spot` / `Bearer fake|` → 同上 95B/2659d7e6
- `spot_token: xxx` 头单独 → 等同匿名（95B/cbb5284e）
- `Bearer fake` + `spot_token` 头 → 等同裸 Bearer（93B/507ea05b，头被忽略）
- 四头集 access_token/timestamp/signature/spot_token → 等同匿名（头集被忽略）
- `Cookie: spot_token=` → 等同匿名

`/apis/wapi/v2/frozen/account/list`
- 无 Authorization → 401 / 86B / 30061110 / 40101611 "empty token"
- 任意非空 Authorization（含 a|b）→ 401 / 181B / **58acb39b**，body = `{"code":40101612,..."unauthorized request"...}{"code":40101611,..."empty token"...}`（两 JSON 拼接）
- 四头集全假 → 等同匿名 86B

## 关键口径
1. #25520 引用的 181B/58acb39b 是「Authorization 存在但无效」态，**不是**匿名基线；匿名是 86B/40101611。
2. wapi 不读 `spot_token` 头/Cookie（与 wallet-api 不同，#4080 结论不能套用）。
3. 存在性判定：`|` 出现即算 spot 存在（空串也算）；两段齐备才进入真校验，spot 段内容不可区分 → 无 decoder/算法 oracle。
4. 复合分支 per-handler：balances 单错误体，frozen 双错误体拼接。
5. wapi 叶面窄：v1/orders、v1/accounts、v2/bills 均 404；扩叶应从前端 JS bundle / APISIX 路由侧取。
6. 传输：偶发 code=000（CONNECT 200 后无响应），重发结果一致 → 抖动而非按 payload 拦截。

证伪条件：任一门禁叶无有效令牌返回业务 JSON，或同档位 status/len/sha 偏离上表，或 spot_token 头/Cookie 改变错误族。
