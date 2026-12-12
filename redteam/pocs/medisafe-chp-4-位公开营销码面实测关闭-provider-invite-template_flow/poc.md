负面情报（已实测，byte-level）：
2026 年从 medisafe.app.link 公开短链解出的 4 位 CHP 码（48KM/CARE/QNN5/NFUC/76QV 等）是 Branch 营销归因码（~channel/~campaign/user_source 性质），不是患者邀请对象标识，打不通任何 PII 兑换口。

实测矩阵（自控 A=31946560 的 v3 Bearer，且 client-ext sync 正控 200/1,026,450B 证明 token 被接受）：
1) GET https://api.medisafeproject.com/api/v3/user/{self}/provider/invite/{code} → 真码 48KM/CARE/QNN5 与随机 ZZZ9 全部 400/17B "No provider found"，sha 99c0cd170685e35a 同构。
2) POST https://api.medisafeproject.com/api/v3/user/{self}/template_flow/{code}?country=US&lang=en body {} → 400/29B "couldn't find relevant module"（只有 program 级字面量 flow_key 才会 200，见另一结论），码值不被当 flow_key 消费。
3) client-ext GET /client/account/{aid}/profile/{pid}/promo_code/{code}/flow/{flow_key}（DEX 记录的四段形态）→ 全部 404 / len=0 / sha e3b0c442（空体）= 生产未注册该 shape；匿名同 path 400/70B "REQUEST_HEADER_ISSUE: No authorization in header"。
4) client-ext 三段变体 GET /client/account/{aid}/promo_code/{code}/flow/{flow_key} → 真码与随机码全部 500/50B UNKNOWN_ERROR，sha d2266600a98cfd8d，且与无关端点 …/profile/{pid}/program_data 的 500 同 sha → 通用错误处理器先失败，响应与码值无关。

可复用判据：
- 「真码 vs 随机码逐字节同构（status+len+sha 三同）」是营销码面关闭的硬判据；做对照时必须同时确认 token 在目标主机可用（正控端点跑 200），否则 401/403 会被误读成码无效。
- client-ext 上 DEX 记录的路径形状不一定等于生产注册路由：四段 promo path 404、三段变体才进 handler，说明照 DEX 形状打 client-ext 会出现假阴性，建议先跑 sync 正控确认路由族。
- client-ext 的 program_data / record / query 在自控且空数据的账号上恒 500 UNKNOWN_ERROR(d2266600)，是服务端自身报错，不是鉴权拒绝。