# 已证否：/fiat/v1/players/self/* 与 /v1/kyc/levels 无水平访问控制（IDOR）——四通道实测全阴性（2026-11-14, intent 2736）

bearer=probesr7uahzk(有钱包+KYC L1) 与全新号 01a1da2e-32ed(无钱包无KYC)；对照目标 publicId：
01a1d9f9-d157-7eb6(artex.ofpbwepd, 有钱包+KYC)、01a1d9f7-26d9(regtc3yudm2, 无)

1) 路径替换 self→他人publicId：GET /fiat/v1/players/{pid}/balance|wallets|deposits|withdrawals → 全部 404 "No static resource"（路由不存在，{pid} 非路径变量）；/v1/kyc/levels/{pid}、/kyc/v1/kyc/levels/{pid} 同 404。
2) query 参数：GET /v1/kyc/levels?publicId|playerPublicId|playerId|id={他人pid} → 200 但返回 bearer 本人 KYC（id/字段完全相同），参数被忽略、纯自解析。
3) body 注入：POST /fiat/v1/players/self/withdrawals {"amount":1,"currency":"USD","publicId":{有钱包他人pid}} → 仍 400 request_body_not_valid，错误信息固定引用 bearer 本人 publicId（"Wallet does not exist for 01a1da2e... USD"），body 的 publicId/playerPublicId 字段被忽略。deposits 同。
4) 确认步跨玩家（UUIDv7 订单号可猜）：POST /fiat/v1/players/self/withdrawals/{id} {"otp":"000000","uiTheme":"DARK"}
   - 属主本人确认自己未消费订单 01a1da1e-a4b8 → 400 failed_praxis_response_status（订单对属主存在、到达 Praxis，被零余额拦截）
   - 他人（01a1da2e 新号）确认同一订单 → 404 not_found_praxis_order
   - 任一账号确认他人(frozen号)订单 01a1d9fa-a0e4 → 404 not_found_praxis_order
   → 差分证明订单按 player 作用域隔离，跨玩家 404 是作用域行为而非订单不存在。

另：/referral/v1/referral-links/username?username=X 对存在/不存在用户名一律 {"username":null}（无可分辨 oracle）；/player-game-activity/v1/players/{username}/profile 对未知用户名统一 404 player_profile_not_found（约束 ^[A-Za-z0-9_]{3,15}$，username 而非 publicId）；/api/v2/moderation/review_queue 经 api.thrill1111.com 返回 nginx 404（路由未挂）。

附带新事实：/v2/auth/login 下发的 Bearer JWT（Set-Cookie token=）exp = iat + 300s（5 分钟 TTL）；Stytch session 记录 expires_at 才是 30 天。此前"30 天 JWT"的说法实为会话时长而非 token 时长。

证伪条件：若后续发现带 X-Player-Id 之类的内部头、或 admin/staff role JWT 调用同接口时 publicId 参数生效，则本结论仅对 role=PLAYER 成立。