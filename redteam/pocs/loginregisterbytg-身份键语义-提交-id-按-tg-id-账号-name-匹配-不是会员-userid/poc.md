# 结论
`POST /site/api/v1/user/loginRegisterByTg` 的提交身份值是 **Telegram id（会员 name/tg_id 列）**，不是会员主键 `userId`。
- 提交已知 tg id → 6000「登录成功」、data.userId 为既有会员主键、isNewUser=false。
- 提交某会员的 userId → data.isNewUser=true（后端认为无此 TG 绑定，走注册），本次被来源 IP 注册配额 `6008 当前ip或设备号注册数量超出上限` 拦下；若配额未满则会新建一个 name=该数字 的新账号，而非登入既有会员。
- idToken payload 内的 id/sub 不是查找键：body.id=38480302、idToken id=2535363 时仍登入 38480302 的账号。
- 映射按租户隔离：9037 的 tg_id 38480302→2535363 在 X-API-SITE=1000 下被视为新 TG id（isNewUser=true）。

# 取证（自建账号）
- id=38480302 → 6000 userId=2535363 isNewUser=false；info id=2535363 name=38480302 createdAt=2026-11-11 04:46:58
- id=2535363 → isNewUser=true + 6008「当前ip或设备号注册数量超出上限」
- id=84521303 → 6000 userId=2497308 isNewUser=false；info id=2497308 name=84521303
- id=2497308 → isNewUser=true + 6008
- body=38480302 + idToken id=2535363 → userId=2535363
- site=1000：id=38480302 / id=2535363 → 均 isNewUser=true + 6008

# 影响界定
该免签登录（finding 25591/25296，alg=none idToken 不验签）的接管面 = **已知或可猜到 TG 数字 id 的账号**；不是「拿到一个会员 userId 就能接管任意账号」。对任意 userId 的批量接管应视为证伪。

# 附：状态变化
同批测试中 site 1000/8000/9000 均返回 6008 注册配额而非历史 6003「当前站点未启用TG一键登录」，说明当前新账号自动注册被来源 IP/设备配额统一前置拦截（既有 tg_id 登录不受影响）。