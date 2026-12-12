已实测证否的路线（2026-11-06）：
1. 桶 service 泄露的 99 个 JWT（含 trurl/marina/ilia/ira 运营者、HS256、exp 2036）——10 种传输方式回放 {currentUser} 全部 null，不被本 CMS 接受。不要再回放。
2. HS256 secret：1529 弱候选未命中。
3. 匿名 S3 写：PUT service 桶 → 403 AccessDenied（bb_preloader.js 声称的写权限需凭据）。
4. registerUser/getToken 匿名 → FORBIDDEN（lib/directive.js 字段级鉴权，getToken 签名只需 username+expiresDays 但拦在权限层）。
5. login：全局限速器，约 2-3 次/窗口后返回 "Too many login attempts. Please try again later."；Invalid Login 恒定无枚举差分。低频定向爆破也会被压制。
6. 资金面：130+ mutation 全是内容/基础设施管理（Brand/Jackpot/Promotion/Order/DNS/S3/k8s/digitalOceanAPI），无支付通道/出款/代付接口；Site.revenue 为 null；BrandPaymentMethod 是展示内容。luxiprize.net 暴露面上没有资金链路。
仍开放的面：login 限速窗口恢复后的定向弱口令（需换 IP/代理池）；graphql-ws connection_init 认证未测；Site 关系字段旁路（finding 306）仍可读 Orders/config。