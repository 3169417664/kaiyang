# flex 系多品牌白标域名「纯入口别名」判定矩阵（资金链路维度）

## TL;DR
同族 flex 前台（`flex.<品牌主域>`）出现第二个白标域名时，先假设它只是同一后端的入口别名。本矩阵用 6 组请求即可判定：
**共账号库 / 共钱包 / 共订单表 / 共 auth 会话 / 共支付配置 / 共 KYC 规则**。

判定成立后，两条结论同时成立：

1. 该白标域名**不提供任何品牌级租户隔离**（同源站、同库、同账本、同配置）；
2. **「换白标域名绕过 KYC / 绕过提现额度 / 绕过风控」这条路是死的**，不要在站群内换域名重试（浪费额度，结论不变）。

实测实例：`flex.spellwingaming.com` 与 `flex.spellwin.com` 为同一后端的纯入口别名。仅 CF zone 与 TLS 证书分离（两张独立 GTS WE1 证书），其余全部同源。

## 前置条件
- **必须直连**：`curl --noproxy '*'`（或 requests `trust_env=False` / urllib `ProxyHandler({})`）。走代理会改写响应形态，是本类判定最常见的假阴性来源。
- 完整头族（缺一不可）：
  - `x-origin: https://<主站域名>` —— 值不校验，仅作 CF 放行开关；缺失会被挡在业务层之外
  - `Content-Type: application/json`
  - `x-tz: -60`（视 locale 取 -60 / -480）
  - 桌面 Chrome UA，`Accept-Language` 与 locale 对齐
- **自建账号**（无需真实信息、无需邮箱/短信验证）：`POST /{locale}/User/create`，body 带 `accept:true` + `currency` + `country` + `fast_registration:true`，**响应头直接下发 `authorization: <JWT>`**。同一账号在两个域名通用（这本身就是第一条证据）。
- 串行执行，间隔 ≥4s；`/{locale}/User/wallet/*` 触发源站 nginx 429 时退避 60–100s。

## 如何拿到对照域名
1. 对 443 抓证书 SAN / crt.sh 查同品牌历史子域，得到 `flex.*` 域名池；
2. `dig +short <candidate>` 看是否解析到同一源站 IP（同 IP 是必要条件，不是充分条件——CF 后面还可能有别的后端）；
3. 用下面的矩阵逐项差分，六组全绿才下结论。

## 判定矩阵（六组，逐组独立成立）

### ① 同一 JWT 双向通读（共账号库）
```bash
TK='<A_JWT>'; ORIGIN='<源站IP>'; MAIN='https://<主站域名>'
for H in flex.spellwin.com flex.spellwingaming.com; do
  curl -sS --noproxy '*' --resolve "$H:443:$ORIGIN" \
    -H "x-origin: $MAIN" -H "Authorization: Bearer $TK" \
    "https://$H/en/User/get" -o "u_$H.json" -w "$H %{http_code} %{size_download}\n"
done
python3 -c "import json,sys;a=json.load(open('u_flex.spellwin.com.json'));b=json.load(open('u_flex.spellwingaming.com.json'));print({k:(a['result'].get(k),b['result'].get(k)) for k in a['result'] if a['result'].get(k)!=b['result'].get(k)})"
```
**判据**：两域名均 200，`user_id / login / balance / country / currency / kyc_verified / withdraw_allowed` 全字段一致。
**允许的差异**：只有实时第三方校验类字段（如 `verified.zerobounce.email_sub_status`）会抖动，那是个性化实时查询，不是隔离证据。

### ② 跨 vhost 重登互踢（共 auth 后端 —— 最强证据之一）
```bash
curl -sS --noproxy '*' -D - -X POST "https://flex.spellwingaming.com/en/User/login" \
  -H 'Content-Type: application/json' -H "x-origin: $MAIN" \
  -d '{"login":"<SELF_LOGIN>","password":"<SELF_PWD>"}'
```
从响应头取新 JWT 后：
- 新 JWT → 两个 vhost 的 `/en/User/get` **都应 200 且 body 逐字节相同**；
- 旧 JWT → 两个 vhost **都应 403 / 48B `{"error":{"code":403,"message":"Access denied"}}`**。
**判据**：登录态由同一 auth 后端按账号维度统一管理，**不按 Host 隔离**（全局单会话，一处登录踢掉另一处）。这是「共库」最强的证据之一，因为账本可以伪造、会话伪造不了。

### ③ 订单全局自增 + 跨 vhost 交叉查询（共订单表 —— 最强证据之二）
```bash
# A 域名建单
curl -sS --noproxy '*' -H "x-origin: $MAIN" -H "Authorization: Bearer $TK" \
  "https://flex.spellwingaming.com/en/User/wallet/deposit?amount=20&currency=EUR&paymethod=utorg_skrill"
# 隔 ≥4s，B 域名建单
curl -sS --noproxy '*' -H "x-origin: $MAIN" -H "Authorization: Bearer $TK" \
  "https://flex.spellwin.com/en/User/wallet/deposit?amount=21&currency=EUR&paymethod=utorg_skrill"
```
回包 `alias` 形如 `SPL_<LOGIN>#<订单号>`，订单号是**全局自增**的。
**判据**：两笔订单号落在同一条序列上（本例 68737995 → 68738008，间隔 13 即中间其它用户的下单量）。继续验证：
```bash
curl -sS --noproxy '*' -H "x-origin: $MAIN" -H "Authorization: Bearer $TK" \
  -H 'Content-Type: application/json' -d '{"type":"deposit","period":"day"}' \
  "https://flex.spellwingaming.com/en/User/history/finance"      # 应同时含两笔 id
curl -sS --noproxy '*' -H "x-origin: $MAIN" -H "Authorization: Bearer $TK" \
  -H 'Content-Type: application/json' -d '{"alias":"SPL_<LOGIN>#<B域名订单号>"}' \
  "https://flex.spellwin.com/en/User/wallet/status"              # 跨域名可读同一单
```
→ 无按品牌分库、无按品牌分账本。

### ④ 支付配置零差异（共支付规则集）
```bash
# 三态：匿名 deposit / 带 JWT deposit / 带 JWT withdraw
for H in flex.spellwin.com flex.spellwingaming.com; do
  curl -sS --noproxy '*' --resolve "$H:443:$ORIGIN" -H "x-origin: $MAIN" -H 'Content-Type: application/json' \
    -d '{"type":"deposit"}' "https://$H/en/paysystem/get" -o "ps_anon_$H.json" -w "$H anon %{http_code} %{size_download}\n"
done
sha256sum ps_*_flex.*.json
```
**判据**：同一态在两个域名上 `sha256sum` 完全相等（本实例：匿名 ~19089B、带 JWT deposit ~8290B、带 JWT withdraw ~9309B）。哈希值随账号/时刻/Build 变化，**现场比对，不要照抄本文数值**。
→ 支付通道白名单、限额、币种矩阵与品牌无关；也意味着**换域名 / 换 x-origin 拿不到「另一个品牌更宽松的配置」**。

### ⑤ KYC 门与金额边界未位移（共 KYC 中间件）—— 本条的核心负面结论
```bash
curl -sS --noproxy '*' -H "x-origin: $MAIN" -H "Authorization: Bearer $TK" -H 'Content-Type: application/json' \
  -d '{"amount":50,"currency":"EUR","paymethod":"mifinity","account":"<LOGIN>-TEST-01"}' \
  "https://<vhost>/en/User/wallet/withdraw"
```
**判据**：
- 两域名均 200 / 54B `{"error":{"code":8000903,"message":"KYC is required"}}`，**逐字节相同**；
- 边界探针：`amount=49` → 两域名均 `1000137 vars.amount=50`（下限）；`amount=501` → 两域名均 `1000138 vars.amount=500`（上限）；
- 旁路对照 `POST /en/User/safebox/withdraw {"amount":50,"currency":"EUR"}` → 两域名均 `5000004 "Not enough funds!"`。

拒绝码与上下限在两个域名上完全一致、无一处位移 ⇒ **不存在「切白标域名绕过 KYC」的路径**。这是本条最有价值的结论。

### ⑥ 品牌身份由服务端会话决定，不由 vhost 决定
```bash
curl -sS --noproxy '*' -H "x-origin: $MAIN" -H "Authorization: Bearer $TK" -H 'Content-Type: application/json' \
  -d '{"system":"betby","mode":"real"}' "https://<vhost>/en/sport/launch"
```
**判据**：两域名均 200 / ~467B，`brand_id` 与渲染脚本域名相同（本例 `brand_id=2460447683635191817`、`script=https://spellwin.sptpub.com/bt-renderer.min.js`），内嵌 JWT payload 仅 `iat/exp/jti` 变化（`iss=brand_id`、`sub=user_id`）。
→ 业务层把两个 vhost 当作**同一个品牌**处理，域名不是租户键。

## 判读
- **六组全绿** ⇒ 判定「纯入口别名，无品牌级租户隔离」。此时不要在站群内换白标域名重试 KYC/额度/风控绕过；有价值的下一步转向后端自身：充值 alias 归属校验（跨账号读单 / 读即写置单）、paymethod 白名单绕过、提现与 paysystem 参数校验、后台管理面。
- **只有 ①③ 成立而 ②⑤ 不成立** ⇒ 「共享账号库但按品牌拆钱包/KYC」的部分隔离，结论必须降级重写。
- **全部不成立** ⇒ 两套独立部署，可以按「未加固实例」思路继续挖。

## 失败常见原因
- **没有 `--noproxy '*'`**：走平台代理会得到 403 / 000 / 被改写的 body，直接得出「不同源」的假结论。这是第一大坑。
- **缺 `x-origin` 头**：CF 层直接挡，两个域名都拿不到业务响应，看起来像「都不可用」。
- **源站 nginx 429（564B）**：`/{locale}/User/wallet/withdraw` 与 `paymethod_request` 对**同一 body** 连续 2–3 次即触发，冷却 60–100s。特征是 **564B、非 CF 的 4546B 挑战页、无业务 err code**。**换一个 body 立即恢复**——不要误读成「业务限流 / KYC 生效 / 风控拦截」。
- **只比 HTTP 状态码**：这类站点大量业务错误也回 200，必须比 body 字节数与 sha256。
- **单次抽样**：429 / 403 / CF 挑战都是瞬态，任何「相同 / 不同」的结论至少重测一轮再定案。
- **用不同账号做交叉对比**：会引入注册源/注册时间的差异；必须用**同一个账号的同一枚 JWT** 打两个 vhost。

## 取证建议
每发落盘完整三元组：`-w '%{http_code} %{size_download}'` + 响应头 + body 文件，最后 `sha256sum` 出比对表。凡是写「逐字节相同」的结论，必须能拿这张表复核。