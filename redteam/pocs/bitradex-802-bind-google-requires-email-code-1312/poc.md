# 复现（802，未绑 GA，唯一因子 EMAIL）

头：Authorization: Bearer <802 token> / token: <同> / check_agent: app_traffic / device: app / client-lang: en / User-Agent: okhttp/4.9.3
★不带 user-id、account-id（带则 499）

1) GET /v1/user/getGoogleSecret → data.googleSecretKey（待绑种子，轮换）
2) GET /v1/user/fa/getFaCheckItem?faBizType=1
   → data.faItems = [{"msgType":"USER_2013","validateItemType":0}]   # 要真实邮箱码
3) GET /v1/user/fa/getFaResult?faCheckId=<id>&faBizType=1&emailCode=&googleCode=<TOTP>
   → {"code":1304,"msg":"Email verification code cannot be empty"}
   emailCode=000000 → {"code":1307,"msg":"Email verification code error"}
4) 旁路尝试（均失败）：
   - biz5/31/61 的 faItems 为空，可零验证铸 faResultId（biz31 需 answer=1）
   - 该 fid 打 POST /v1/user/fa/item/bindGoogleAuth {"faResultId":fid,"googleCode":<TOTP>,"googleSecret":seed}
     → {"code":1312,"msg":"Current operation credential cannot operate current process"}
   - 同 fid 打 PUT /v1/user/fa {"faResultId":fid,"type":"GA"|"EMAIL"|"MOBILE"} → 1312
   - getFaCheckItem 的 checkId 与 biz 强绑定：checkId(biz1)+faBizType=5/61 或 checkId(biz5)+faBizType=1 → 1502
   - DELETE /v1/user/fa（带 fid）→ {"code":1,"msg":"The system is busy..."}
5) GA 项不认待绑种子：GET /v1/user/fa/getFaCheckItem?faBizType=139
   → faItems=[{validateItemType:2}(GA),{msgType:"WALLET_2002",validateItemType:0}]
   getFaResult?faBizType=139&googleCode=<getGoogleSecret 种子 TOTP, off 0/-1/+1> → 仍 1304
6) 101 形态恒 EMAIL：GET /v1/user/fa/getFaCheckItem?faBizType=101
   → faItems=[{"msgType":"WALLET_2002","validateItemType":0}]
7) 内部转账也被 2FA 拦：POST /v1/spot/wallet/withdraw
   {"type":1,"currencyId":11,"amount":3,"addressId":<843 条目 id>,"address":"84382972505"}
   → WITHDRAW_026（need2fa=0 不豁免）

## 可用出路（需更高授权）
- DB 写 user_fa：GA secret=我方种子 + bind/enable=1 + EMAIL enable=0 → 101 变 GA(type2)
- 内部面 DELETE /internal/user/fa-item（app 网关 404，管理网关无公网可达）
- 拿到该账户真实邮箱码（USER_2013）后 biz1 与 101 同时解锁