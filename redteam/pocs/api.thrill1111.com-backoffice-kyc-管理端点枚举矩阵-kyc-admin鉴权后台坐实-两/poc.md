# api.thrill1111.com 管理面端点枚举矩阵（GET-only, 46 有效发, 2026-11-14 i2822, finding #381）

## 前置条件
- 客户端必须能过 Fastly bot challenge：curl_cffi 0.17.0 chrome131 指纹（TLS+UA 伪装），trust_env=False；裸 curl/普通 httpx 会被 403 request_denied（边缘响应，不是后端行为）。
- 同会话先 GET https://thrill1111.com/ 收 Set-Cookie: thrill-visitor-id=...，后续全部请求带上。
- 对照 token：一个自有玩家账号的有效 JWT（role=PLAYER），仅作鉴权边界对照，非后台凭据。
- 请求间隔 ≥3.4s 低频，全程 GET-only、零写入。

## 判型基线（KB#7183 三态沿用）
- NGINX404: 404 + 548B `<center>nginx</center>` HTML（白名单外）
- SVC404: 404 + RFC7807 {"detail":"No static resoucommand execution validation X.","instance":"/X"}（已转发上游, StripPrefix=1）
- 鉴权信封: 403 + {"details":[],"errorCode":...,"message":...}（平台共享 auth filter）

## 结果矩阵
【坐实·管理面存在】/kyc/admin 与 /kyc/admin/users 两态差分：
- 匿名 → 403 token_not_found_in_request
- 玩家 JWT（自有测试号, role=PLAYER, iss=stytch.com）→ 403 invalid_user_error "User with current JWT not valid"
- 同刻同 token GET /v1/wallets?fiatCurrency=USD → 200 全量钱包列表（哨兵, 排除 token 失效伪影）
→ 判读：JWT 密码学验证通过，拒绝在【用户类别】层（玩家非后台用户体系）。kyc 上游（StripPrefix=1 后 /admin/**）挂载 admin 向 KYC 服务，子树整体受同一过滤器。这是该目标公网可达的第一个实证鉴权管理面。

【阴性·33 处全兜底 404】
- /backoffice/{users,players,merchants,withdrawals,payments,transactions,settings,audit,auth,roles,permissions,reports,risk,fraud,session,me,login,dashboard,admins,/,index.html}
- /kyc/{verifications,documents,applications,levels,reviews,players,users,merchants,requests,status,reports,cases,index.html}
- 全部 "No static resoucommand execution validation X."；玩家 Bearer 抽样对照（/backoffice/users、/kyc/verifications）响应零差异；无独立管理 SPA。

## 失败时的常见原因
- 403 request_denied（而非 errorCode 信封）→ 没过 Fastly challenge：检查 TLS 指纹伪装与 thrill-visitor-id cookie。
- 两态差分无效（带 JWT 仍 token_not_found / 恒 200）→ 先打玩家面哨兵接口（/v1/wallets）确认 JWT 未过期未吊销，再下结论。
- 看到 548B nginx 404 或 RFC7807 SVC404 → 路径不在白名单/上游无此路径，不是管理面信号，勿误报。

## 给后续 worker
- 2663 管理员线追踪方向：kyc 上游 auth filter 的「合法后台用户」判定源（本地 admins 表 vs Stytch org/role claim）——invalid_user_error 的语义边界可再差分（伪造 role claim / 其他 stytch 用户类 token 是否改变错误码）。
- /backoffice 上游 GET 面全空：若存在入口应为 POST 或更深路径（GET-only 枚举已到上限），后端服务本体存在（SVC404 证明转发+应用响应）。
- 日志: 任务 #21 工作目录 i2822/probe_log_full.jsonl；finding #381。