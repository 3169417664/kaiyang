# JWT 令牌域未隔离识别法：三分支 401 响应语义判定 admin/客户端共用签名密钥

## 一、原理

多层鉴权中间件通常按顺序返回不同错误：

| 层 | 判定内容 | 典型响应（本族实例） |
|---|---|---|
| 第一层 | 令牌存在性 | `{"error":"未授權"}` 21B |
| 第二层 | 签名校验 | `{"error":"無效令牌"}` 24B |
| 第三层 | 角色/权限 | `{"error":"無管理員權限"}` 30B |

只有**第三层**的响应，意味着第二层的 HMAC 签名校验对这份来自「另一套面」的令牌**通过了**。若两套 API 用不同密钥，真令牌必然落回第二层（「無效令牌」）。

## 二、前置条件

- 目标同时暴露 C 端用户 API 与 admin API（常见同 IP 不同端口 / 不同 vhost / 不同路径前缀）。
- 一个**自有**的 C 端低权限账号（可正常登录拿到 JWT）。禁止使用他人凭据。
- `curl --noproxy '*'` 直连源站；平台 mitm 代理会造成链路串台、响应改写。
- 请求带正确 `Host` 头（vhost 路由必需）。

## 三、复现步骤

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# 1) 取自有 C 端 JWT
curl -sS -k --noproxy '*' -X POST -H "User-Agent: $UA" -H 'Content-Type: application/json' \
  --data '{"phone":"<REDACTED>","password":"<REDACTED>"}' \
  https://<c端域名>/api/auth/login
# → 200 {"token":"eyJhbGciOiJIUzI1NiIs...","user":{"id":<uid>,"is_admin":false,...}}
TOK='<上一步取得的 JWT>'

# 2) 三分支基线（缺一不可，否则无法区分"验签通过"与"路由不存在"）
curl -sS --noproxy '*' -H "Host: <域名>" -H "User-Agent: $UA" \
  http://<ip>:<admin_port>/api/admin/me
# → 401 | 21B {"error":"未授權"}

curl -sS --noproxy '*' -H "Host: <域名>" -H "User-Agent: $UA" \
  -H "Authorization: Bearer faketoken123" http://<ip>:<admin_port>/api/admin/me
# → 401 | 24B {"error":"無效令牌"}

# 3) 核心：C 端 JWT 打 admin 面
curl -sS --noproxy '*' -H "Host: <域名>" -H "User-Agent: $UA" \
  -H "Authorization: Bearer $TOK" http://<ip>:<admin_port>/api/admin/me
# → 401 | 30B {"error":"無管理員權限"}   ← 第三层：验签已通过
```

JWT payload 解码示例：

```json
{"auth_iat_ms":1794558585978,"exp":1794817785,"iat":1794558585,"user_id":5620}
```

无 `aud` / `iss` / `scope`，佐证令牌域未隔离。

## 四、判定矩阵

| 观测 | 结论 |
|---|---|
| 真令牌响应 == 假令牌响应（同长度同文案） | 不同密钥，边界正常 |
| 真令牌响应为角色/权限类错误（长度更大、文案不同） | **共用密钥、令牌域未隔离** |
| 真令牌直接 2xx | 鉴权缺失（更严重，直接访问控制验证） |
| 真令牌 404 | 路由不存在，**不是**鉴权差异，需换端点重测 |

## 五、全量验证（证明「鉴权无漏挂、密钥共用面覆盖整个后台」）

拿到第三层响应后，必须逐条跑 admin 路由，否则无法区分「单点漏配」与「架构级共用密钥」：

```bash
for R in announcements banners checkins coin-exchange-settings coin-records configs \
         daily-tasks detailed-stats diamond-records dramas episodes feedbacks home-videos \
         investment-products investments invitations me operation-logs orders permissions \
         recharge-settings recharges shipping-addresses unlock-records user-finance-records \
         users verifications vip-episode-settings vip-plans vip-records withdrawal-settings withdrawals; do
  printf '%-28s ' "$R"
  curl -sS -o /dev/null -w '%{http_code} %{size_download}\n' --noproxy '*' \
    -H "Host: <域名>" -H "User-Agent: $UA" -H "Authorization: Bearer $TOK" \
    "http://<ip>:<admin_port>/api/admin/$R"
done
# 期望：全部 401 | 30B（本族实例 33/33）
```

再补 11 条子路由/写面（这些才是真正值钱的放大面）：

```
GET/POST /api/admin/users/<id>/passwords     # 读/重置任意用户口令
POST     /api/admin/users                    # 建管理员
POST     /api/admin/users/<id>/adjust        # 手工调账（直写资金）
PUT      /api/admin/users/<id>
PUT      /api/admin/permissions              # 改权限
PUT      /api/admin/orders/<id>/status       # 订单状态写
PUT      /api/admin/withdrawals/<id>/review  # 提现审核
PUT      /api/admin/recharges/<id>/status    # 充值状态写
GET      /api/admin/users/<id>/invitation-detail
POST     /api/admin/users/<id>/kick
GET      /api/admin/users/<id>/direct-invites
```

本族实例：11/11 全部 401 | 30B。（`GET /api/admin/users/<id>` 为 404|18B，属路由不存在，与鉴权无关。）

## 六、命中后的收口动作（避免只写一条「架构缺陷」就结束）

拿到「共用密钥」只是定性，必须继续把可放大面探完，全部阴性才能收口：

1. **离线密钥强度验证**（零目标流量）：用自有 JWT 的 `header.payload` 做 HMAC-SHA256 比对，跑定向业务口令 + `rockyou.txt` 量级字典。本族实例 95 条定向口令 + 14,344,390 条 rockyou 全未命中（`ALL_NO_HIT`），说明密钥不是弱凭据，伪造令牌此路不通。
2. **mass assignment**：向 `PUT /api/user/profile` 注入 `is_admin:true` / `role:super_admin` / `balance:999999`。本族实例返回 200 但字段未变（`is_admin` 仍 false、`role` 未改写、`balance` 仍 0），纯权限字段在另一部署直接 `400|27B {"error":"無更新內容"}` —— 字段白名单生效。
3. **admin 口令面**：用已知 C 端真实口令去撞 `admin/login`，并观察是否存在账号枚举差异/耗时差异。本族实例六种输入全部精确 `401|33B`，耗时 0.37–0.44s 一致，admin 账号库与 C 端分离、口令不通用。
4. **注入面**：`phone` 字段打时间盲注探针（`' OR SLEEP(5)-- -` 等 4 条），观察是否出现延迟分叉。本族实例全 `401|33B`，耗时与基线同量级。

四项均阴性 ⇒ 定级为**认证架构边界缺失（横向放大面）**，而非可直接利用。

## 七、影响评估要点

共用密钥意味着 admin 侧不存在独立密钥边界：C 端任何密钥泄露 / 签名一致性弱点，等价放大到整个后台写面。若后台还叠加**明文 HTTP**（无 HTTPS/HSTS）与 `Access-Control-Allow-Origin: *`，令牌可被链路嗅探、也可被任意第三方网页跨域使用。

本族实例的写面价值：重置任意用户口令、建管理员/改权限、手工调账、提现/充值/订单状态写、全量资金数据读取。一旦密钥泄露即直接贯通，无需再破第二层。

## 八、坑

- 必须携带正确的 `Host` 头（vhost 路由）；同一 IP 不同端口可能是不同部署，admin 面常挂在非标端口。
- 平台代理会造成链路串台，用 `curl --noproxy '*'` 直连源站。
- 令牌分段中的 `role` / `is_admin` 字段可能是**装饰性**的（本案例 profile 里 `role:"admin"` 但 `is_admin:false`，服务端不认），别只看字段值，要看实际响应分支。
- 三种 401 必须**同时**取到；只有「真令牌返回异常」而无基线，无法排除路由/中间件差异。
- 注意区分 404（路由不存在）与 401/403（鉴权差异）。

## 九、修复建议

- admin 与 C 端使用**不同签名密钥**。
- JWT 引入 `aud`（admin / client）与 `iss`，验签后强制校验受众。
- admin 主体走独立管理员表 + 独立会话，不要仅凭 `user_id` 存在性判定。
- 后台强制 HTTPS + HSTS，收紧 CORS，禁止 `*`。