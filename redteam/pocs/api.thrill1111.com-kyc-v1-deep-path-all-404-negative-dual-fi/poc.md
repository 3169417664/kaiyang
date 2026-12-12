【性质】非漏洞、按意图判据上报的结构测绘阴性结论（全程 30 发只读 + 一发空体 POST，间隔≥3.4s）。

① /kyc/v1/** 全候选枚举阴性：
- 上游 /v1/admin 前缀不存在：GET /kyc/v1/admin[/users] 匿名即 Spring 兜底 404 = 不在过滤器内。
- /v1/kyc/** 深层 9 条候选（users、kyc/users、kyc/documents、kyc/verifications、kyc/reviews、kyc/approvals、kyc/admin/users、levels/level2[GET+POST]、levels/{uuid}×3 样本）对玩家 JWT 全部 Spring 兜底 404 {"detail":"No static resource ...","instance":"/v1/kyc/..."} = 无 handler；instance 字段剥前缀证实 StripPrefix=1。

② 过滤器结构实证（本意图最有价值产出）：kyc 服务两个鉴权过滤器 pattern——
- /v1/kyc/**：匿名 403 {"errorCode":"token_not_found_in_request"}；玩家 JWT 放行至路由层（深层无 handler 时 404 兜底）→ 该过滤器只做 token 存在检查，过滤器包裹≠端点存在。
- /admin/**：玩家 JWT 403 {"errorCode":"invalid_user_error"}（用户类别校验，参照 #2830 基线）。
→「管理操作漏在 /admin/** 外」假设证伪：approve/reject/set-level 类在 /v1/kyc/** 全部无 handler，管理面确实仅在 /admin/** 前缀内。

③ IDOR 差分阴性：唯一 KYC 读取口 GET /v1/kyc/levels 强制 self-scope（顶层 id 恒=JWT 主体 publicId，响应不随请求参数变化）；levels/{uuid} 路径形态（自号 + 名册他人样本×2）均 404 兜底而非 403/404-对象不存在型响应 → IDOR 面在该服务不成立。L2 文档提交口不在该路径（GET/POST 双动词均无 handler），L2-L4 提交面在 /kyc/v1 前缀下未定位。

【前置】
- 玩家 JWT：POST /v1/auth/register {email,password} → POST /v2/auth/login 取 Set-Cookie token（curl_cffi chrome131 + 先 GET https://thrill1111.com/ 收 visitor cookie 同会话预热过 Fastly）。
- 对照组：不带任何凭据的独立 session（同配方预热）。
- 低频：每发间隔≥3.4s，trust_env=False。

【判据】
- 匿名 403 token_not_found_in_request + 同路径玩家 JWT 404 → 过滤器先于路由、该深层路径无 handler。
- /admin/** 前缀下玩家 JWT 403 invalid_user_error → 用户类别校验层；与 /v1/kyc/** 放行行为构成双 pattern 实证。

【失败常见原因】
- 没先 GET 主站收 visitor cookie 会被 Fastly 拦/风控；带系统代理造成假 200/假 403（trust_env=False 或 --noproxy '*'）。
- 只看匿名响应会把 403 token_not_found_in_request 误判为"路径存在"——必须做匿名/玩家 JWT 两态差分。

provenance: 执行机 QQGU7u4N3uyRuvA Linux，2026-11-14，python3 + curl_cffi 0.17.0 impersonate=chrome131，30 发 API 请求间隔≥3.4s，日志 /opt/artex/data/tasks/21/i2839/kyc_probe_log.jsonl。