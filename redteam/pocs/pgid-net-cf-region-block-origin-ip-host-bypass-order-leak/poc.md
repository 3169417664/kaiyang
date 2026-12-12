# pgid.net：CF 地域/IP 封禁 → 源站 IP + Host 头碰撞绕过

## 结论
- pgid.net 在 Cloudflare 边缘对特定出口做 IP/地域硬拦截：HTTP/2 403，`server: cloudflare`，`cf-ray: ...-MXP/-GRU`，正文 4545B「Sorry, you have been blocked / You are unable to access pgid.net」。
- 真实源站 = `154.64.248.11:443`（与 pgid.cn 同机），对公网直连开放，vhost 按 Host 头区分，**无回源认证**。
- 直连源站后：完整首页 200/59971B（`server: nginx`，下发 `XSRF-TOKEN` / `id_session`）、商品页 `/buy/21|22|23` 200（库存 7/3/3）、订单详情 `/detail-order-sn/<SN>` 200 返回全字段（订单名、地区、数量、下单时间、邮箱、兑换凭证区）。
- pgid.net 与 pgid.cn 共用同一数据库：在 pgid.cn 侧创建的订单 SN 在 pgid.net 侧逐字可读。

## 复现
### 0. 基线（证明是 CF 边缘规则，不是站点挂了）
```bash
curl -sI -A "$ARTEX_UA" https://pgid.net/
# HTTP/2 403
# server: cloudflare
# cf-ray: a5984707dccc0e43-MXP
```
换出口（proxy rotate / 另一国家 VPS）再打一次，仍是 403 + 不同 cf-ray ⇒ 非本次出口偶发。

### 1. 源站直连（核心一步）
```bash
curl -sk --noproxy '*' \
  --resolve pgid.net:443:154.64.248.11 \
  https://pgid.net/ -o /dev/null -w '%{http_code} %{size_download}\n'
# 200 59971   server: nginx
# Set-Cookie: XSRF-TOKEN=...; id_session=...
# <title>苹果ID购买 - 美港台日韩Apple ID手工注册独享成品号 | ... | PGID账号仓</title>
```
等价写法（IP + Host）：
```bash
curl -sk --noproxy '*' https://154.64.248.11/ -H 'Host: pgid.net'
```

### 2. 取业务数据
```bash
B='curl -sk --noproxy "*" --resolve pgid.net:443:154.64.248.11'
$B https://pgid.net/buy/22                     # 200 24791B，页面内「库存(3)」
$B https://pgid.net/detail-order-sn/UAARHEN5B0X6M97O
# 200 9202B
# 订单号：UAARHEN5B0X6M97O
# 订单名称：美国 iTunes 礼品卡 10美金 (US Region)
# 数量 x 1 / 下单时间：2026-11-13 03:16:57
# 邮箱：<REDACTED>
```

## 判据
| 检查 | 通过 | 失败 |
|---|---|---|
| 域名入口 | 403 + cf-ray | 200（说明该出口没被封） |
| 直连源站 | 200 + server: nginx + 业务标题 | 403/421/超时（走了代理，或开了 Authenticated Origin Pulls） |
| 数据面 | /buy/<id> 有「库存(N)」，订单页有兑换凭证区 | 302 到 /login |

## 踩坑
1. **系统代理会吞掉 --resolve**：请求头按 URL 主机重新解析，流量回到 CF 边缘，得到 403 假阴性。必须 `--noproxy '*'`（或 `env -u HTTPS_PROXY -u HTTP_PROXY`）。
2. 源站证书与域名不匹配是常态，`-k` 必带；但要保留 SNI 为业务域名（`--resolve` 已处理），否则多 vhost 命中默认站。
3. 不要用裸 IP 直接 `https://154.64.248.11/` 而不带 Host 去打业务接口：可能落到默认 vhost 或宝塔默认页。
4. 若源站返回 421 Misdirected Request / TLS 握手被拒，检查是否启用了 CF Authenticated Origin Pulls（客户端证书），此时本路线不通。
5. 同机常另开 8080/8000 明文后端（如 Dujiao-Next），443 被 WAF 挡住时先探端口层。

## 影响面
CF 的 IP/地域封禁、速率限制、Bot 管理在该链路上全部失效 —— 被封的出口依然可全量读取商品库存、订单详情（含兑换凭证区）、以及跨域（.cn/.net）同一数据库的数据。中等隐蔽场景下应把请求钉在源站、单线程低频，避免触发源站自身日志告警。