# Freshdesk 悬空 CNAME → 未认领门户（可认领型子域接管）判定与上报

## 0. 适用形态与前置
- 目标品牌子域名形如 `idsupport.<apex>` / `support.<apex>` / `help.<apex>` / `kb.<apex>`，
  DNS 上仍是 `<sub>.<apex>. CNAME <portal>.freshdesk.com.`
- Freshdesk 是**自助注册**型 SaaS：portal 名 `<portal>` 全局唯一，谁注册谁拥有；
  自定义域归属只靠 DNS CNAME/TXT 验证 → 品牌方记录没删、账号已释放 = 可被抢注。
- 零凭据、全程只读；有出网即可。
- **本机有系统代理/TUN/fake-ip 时必须 `--noproxy '*'`**，否则 DoH 结论被劫持、404 页被代理页替换，
  这是该手法第一误判源。

## 1. DNS 侧：确认记录仍指向 Freshdesk（必问父区权威）
```bash
SUB='idsupport.<apex>'; APEX='<apex>'; PORTAL='<portal>'
PARENT_NS=$(dig +short NS "$APEX" | head -1)   # 例 brett.ns.cloudflare.com
dig +short CNAME "$SUB" @"$PARENT_NS"          # 权威答案
dig +short CNAME "$SUB" @1.1.1.1               # 公共解析器交叉验证
# 命中：<portal>.freshdesk.com.
```
判读要点：
- 只问递归解析器可能看到缓存残留，权威 NS 的回答才算证据；两者不一致时再 `+tcp` 复核。
- CNAME 链可能有多跳（CDN → freshdesk），要取**末端**是否 `*.freshdesk.com`。
- 若 `<sub>` 同时存在 A 记录或已挂 Cloudflare 代理（灰云/橙云），仍是 CNAME 形态即算。

## 2. 决定性判据：门户账号是否已不存在（"未认领页"）
```bash
curl -sS -D- -o fd.html --noproxy '*' -A 'Mozilla/5.0' "https://$PORTAL.freshdesk.com/"
```
未认领时 Freshdesk 返回（2026-11 实测）：
```
HTTP/2 404
content-type: text/html; charset=utf-8
（size ≈ 1127 字节）
We couldn't find <portal>.freshdesk.com
May be this is still fresh!
You can claim it now at https://www.freshworks.com/freshdesk/signup
```
存在且正常的门户：`HTTP/2 200` + 品牌化帮助台首页 / `/support/login` 登录表单，**不会**出现 claim 提示。

## 3. 阴性/阳性对照（缺这一步会误报）
同一 404 状态码既可能是"路径不存在"，也可能是"账号不存在"，必须对页：
```bash
# 阴性对照：随机不存在的 portal 名
curl -sS -o ctl.html --noproxy '*' -A 'Mozilla/5.0' \
  "https://zzq9x7randomnonexist123.freshdesk.com/"
diff <(sed 's/zzq9x7randomnonexist123/PORTAL/g' ctl.html) \
     <(sed 's/'"$PORTAL"'/PORTAL/g' fd.html) && echo IDENTICAL
```
- `IDENTICAL` ⇒ 目标 portal 与"从未存在"同一状态 ⇒ **账号不存在（可认领）成立**。
- 两份页有差异（例如出现登录框/品牌名）⇒ portal 仍活着，**不是**悬空。

## 4. 确认 SaaS 边缘未配置该自定义域
账号释放后，Freshdesk/Cloudflare 边缘会丢弃 host 配置：
```bash
openssl s_client -connect "$SUB":443 -servername "$SUB" </dev/null 2>&1 | head -3
# 期望：ssl alert handshake failure (40)   ← 没有为该 host 签发的证书
curl -sS -o /dev/null -w '%{http_code} %{redirect_url}\n' --noproxy '*' "http://$SUB/"
# 期望：403  Server: cloudflare          ← 边缘无该 host 的路由配置
```
反例：能协商出 `*.freshdesk.com` 证书并 200 返回帮助台内容 ⇒ 自定义域仍挂在 Freshdesk 上
（属正常接入或另一账号），不能按悬空上报。

## 5. 影响面裁定（必须做，否则等级虚高）
接管方拿到的是 `<sub>.<apex>` 的**内容控制权**，不等于拿到主站会话。逐项核：
```bash
# ① 主站 Cookie 作用域：Domain=.www.<apex> 还是 .<apex>？HttpOnly？
curl -sS -D- -o /dev/null --noproxy '*' "https://www.<apex>/" | grep -i '^set-cookie'
# ② 有无 HSTS / includeSubDomains（影响 http 降级与同站判定）
curl -sS -D- -o /dev/null --noproxy '*' "https://<apex>/" | grep -i strict-transport
# ③ 品牌侧信任面：邮件/文档/合作方是否引用该子域（优惠券、帮助中心跳转、DKIM/CAA 记录）
dig +short TXT "$SUB"; dig +short CAA "$APEX"
```
- `Domain=.www.<apex>` 且 `HttpOnly` ⇒ 接管 `<sub>.<apex>` **读不到**主站会话，
  影响限于钓鱼页/品牌信任滥用，报 **medium**（不要写"账号接管"）。
- 若存在 `Domain=.<apex>` 的**非 HttpOnly** 标识类 Cookie（udid/deviceid/guestid/session），
  则接管子域可直接读取并进一步打认证接口，需按 critical 链式重评。

## 6. 授权边界（红线）
- 判定成立后**立即停**：注册 Freshworks 账号并 claim `<portal>` 是对第三方的真实写操作，
  会改变目标资产归属，属授权边界外。
- 报告措辞用「**可认领悬空 CNAME（claimable dangling CNAME）**」，
  不要写成「已被顶替 / 已被接管」——除非确实观察到非品牌方内容在服务。
- 若客户书面授权并要求 PoC，需：先通知目标方、用独立 canary portal 演练、认领后立刻释放，
  全程留痕。

## 7. 常见失败原因 / 误报来源
| 现象 | 原因 |
|---|---|
| `dig` 返回空或 198.18.x | 本地 Clash/fake-ip 污染，必须 `--noproxy '*'` 且指定 `@1.1.1.1` |
| 404 但仍是品牌页面 | portal 存在（未释放），只是根路径 404 —— 看 `/support/home` |
| 有 claim 页但注册时报"name unavailable" | Freshworks 对已删名有保留/冷却期，结论降级为"潜在" |
| 443 正常出证书、200 帮助台页 | 自定义域仍在另一账号下，非悬空（也可能是**已被第三方接管**，需查内容归属） |
| 父区只有 A 记录指向 freshdesk IP | 不是 CNAME 接入，Freshdesk 验证不会通过，不可认领 |

## 8. 同类可迁移目标（同一判定骨架）
- `<x>.zendesk.com`（Zendesk 自助注册，`/registration/verify` 提示）
- `<x>.helpscout.net`、`<x>.supportbee.com`、`<x>.tawk.to`、`<slug>.wordpress.com`
- 迁移时只改三处：CNAME 末端域名、未认领页指纹字符串、注册入口 URL；
  第 3 步字节级对照与第 5 步 Cookie 作用域核验一律保留。