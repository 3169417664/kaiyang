步骤（全部在真实浏览器内）：
1) 受害者浏览器存在 domain=.bitcasino9.io 的 token（正常登录）。攻击者页面 window.open('https://bitcasino9.io/zh?logoutConfirm')（一次点击），站点 ProfileLogoutListener 在 ~0.5s 后执行 logout()，调用 Next server action logoutUser 并 removeCookie('token') 同时删 host 与 .domain 两枚；实测 12.1s 内 ctx.cookies 中 token 数变为 0，且原 JWT 随后服务端回 401（session 被吊销，不只是删 cookie）。
2) 对同一 popup 重复 postMessage({message:'setConfigs',payload:{token:'<攻击者 JWT>'}}, '*')。站点无 origin 校验，setConfigs 分支对 payload 任意键执行 js-cookie h.set → 写入 host-only token（domain=bitcasino9.io，path=/，httpOnly=false，SameSite=Lax，session cookie）。
3) 结果：jar 仅剩攻击者 host-only token；页内 userManagement.currentUser 直接返回攻击者账号；后续 popup.location 重载到 /zh（0/20/60/180s），jar/currentUser/页面 Authorization 恒为攻击者，跨 ≥3 分钟持久。
4) 对照判据（重要）：不先 logout 直接注入时，jar 为 [domain 受害者, host-only 攻击者] 双 token；重载后 host-only 注入项被站点自身清除、回落受害者身份 → 这种前置下会话固定只在当前页面存活期有效。所以“重载不持久”与“持久”不矛盾，取决于是否先清 domain 副本。
5) 影响：在受害者浏览器内以其身份持久操作；实测同页入金订单归属会随 Bearer 迁移到攻击者账本（finding#8237/#8275）。