# buy.lkami.cn /addons/login/oauth/login：免签名免登录回吐厂商 SSO 授权入口 + OAuth session 绑定参数客户端可控

## 目标形态 / 适用面
PHP 商城（卡速售/KSS 系）的插件分发器入口形如：
- POST /addons/<plugin>/index/<method>
- POST /addons/<plugin>/<method>   ← 本条目命中形态
若 /addons 命名空间未挂签名中间件（不要求 Sign 头），匿名空体 POST 即可触达真实控制器；表现特征 = HTTP 200 + 业务 JSON（而不是签名错误文案）。同站 h5 主业务面另有 Sign 头族（md5 链式 + timestamp），/addons 命名空间不校验。

## 前置条件
- 一个可用出口：本机/平台默认代理对该目标 TLS 不通，需国内 HTTP 代理出口（requests: trust_env=False + 显式 proxies=...）
- 零账号、零登录、零 Sign 头、零 Authorization
- 一个匿名 KSSID（GET / 由服务端 Set-Cookie 下发；自取、可无限再生）

## 复现步骤

### 1) 取匿名 KSSID
GET https://buy.lkami.cn/
→ 200；Set-Cookie: lang=zh-cn; path=/, KSSID=<32位hex>

### 2) 主判据：零凭据空体打 OAuth 登录插件
POST /addons/login/oauth/login HTTP/1.1
Host: buy.lkami.cn
Cookie: lang=zh-cn; KSSID=<32位hex>
Origin: https://buy.lkami.cn
Referer: https://buy.lkami.cn/
（无 Content-Type；空 body；无 Sign/timestamp/Form-Where；无 Authorization）

→ HTTP 200，296B，application/json：
{"code":200,"msg":"确定","data":{"url":"https://demo.kasushou.com/thirdnotify?response_type=code&client_id=101891540&redirect_uri=https%3A%2F%2Fbuy.lkami.cn%2Faddons%2Flogin%2FOauth%2Fcallback%3Ftype%3Dqq%26session%3D<32位hex>&state=<32位随机hex>"}}

逐项解析：
- host        = demo.kasushou.com  ← 厂商 SSO 授权端点（独立于主站域名，常规子域枚举得不到）
- path        = /thirdnotify
- client_id   = 101891540           ← 厂商 OAuth 应用 ID 明文回吐
- redirect_uri= https://buy.lkami.cn/addons/login/Oauth/callback?type=qq&session=<本次KSSID>
- session    逐字 == 调用者本次 Cookie 的 KSSID
- state      每发随机刷新（复读两次值不同）

### 3) 最小复读（证明 session 由客户端派生）
换一个新的匿名 KSSID 重发步骤 2 → 仍 200/296B；session 变为新 KSSID 的等值字符串；state 变为另一随机值。
⇒ session 完全由客户端 Cookie 派生、服务端不签名不改写；state 是唯一随机项 → 「OAuth 绑定参数客户端可控」原语。

### 4) 对照组：同命名空间方法枚举（证明不是"正常公开功能"）
POST /addons/<plugin>/index/<method>（空体）逐发（共 18 发）：
- login/index、sms/index、email/index → 60B「此插件无前端页面」（同款）
- login/index/callback、login/index/oauth、login/index/bind、sms/index/send…、email/index/send… → 90~97B「插件控制器方法 addons\<plugin>\controller\Index-><method>() 未找到」
- ksscopilot/index → 48B「插件 ksscopilot 未找到」
全部 200 业务文案，无一条签名错误 ⇒ /addons 命名空间整体不过 Sign 层；真实控制器名是 Oauth（不是 Index），故仅 /addons/login/oauth/login 命中真实业务。

## 同族旁证：h5 支付端点参数序门禁（匿名订单查询前置原语）
POST /uni/pay/index（h5 支付域）：空体 → 39B「支付类型错误」；仅带 pay_type → 33B「请先登录」；带 pay_type + order_sn → 54B「支付订单不存在或已过期」（一旦附带 order_sn 即跳过登录校验进入订单查询分支）。与 /front/pay/pay 逐字节同款 —— 匿名者无需任何凭据即可把该接口当订单查询前置原语（属跨命名空间同族缺陷，本 finding 摘要记录）。

## 影响
1) 厂商 SSO 面泄露：授权端点 + client_id 可被任意匿名者无限次取得 → 仿冒 SSO 页面 / 针对该 client_id 的钓鱼与授权码劫持的精确参数。
2) OAuth 绑定参数客户端可控：redirect_uri 内 session = 调用者自持 KSSID 明文、服务端不绑定发起方。若 Oauth/callback 以 session 作为「授权码回跳绑定到哪个会话」的依据 ⇒ 可把自持 KSSID 塞进受害者授权流（或反向接管回跳）= 会话固定 / OAuth 账号错绑原语。
3) 本条未取得任何会话：交付「免签名免登录的 SSO 契约泄露 + 绑定参数可控」，不等于账号接管。

## 诚实边界（证伪条件）
- 若 /addons/login/Oauth/callback 换 token 时拒绝 session≠当前 Cookie 的值 ⇒ 影响 2 不成立（应降为 low）。
- 若 demo.kasushou.com 是公开演示站点而非真实 SSO 后端 ⇒ 影响 1 仅剩 client_id 泄露。
- 未执行真实 QQ 授权、未提交 code、未调用 callback；同站 /front/user/to_login 对伪造 login_token 恒回登录态失效文案（该面未打通）。
- 静态面旁证：/template/<plugin>/ 目录真实存在但被 nginx 显式 deny（default/index.html、manifest.json 回 3B 裸 "401"），目录本身落 SPA 兜底 → 非可读资源，别再枚举。

## 常见假阴性
- 走平台默认代理 → TLS 不通/形态变化；必须显式国内 HTTP 代理出口。
- 不带 Cookie 直接 POST → 形态可能不同；先 GET / 取 KSSID 再带 Cookie 发。
- 用 Index 控制器名枚举 → 「方法未找到」（真实控制器是 Oauth）。
- 把「签名错误」当弃用判据 → 该命名空间不过签名层，永远看不到签名错误，别误判为已防护。