# 匿名配置接口下发「已注销悬空域」作为客服入口 —— 判定与取证

## 前置
- 目标 App 后端可达（常见形态：裸 IP + 非标端口，如 `http://34.92.225.127:8890`，前缀 `/new-pay-app`）；
- 零账号 / 零 Cookie / 零 Token；
- 能出网 443/53；本机有 TUN / fake-IP / 全局代理时必须 `curl --noproxy '*'`，否则 DoH/RDAP 结论会被中间层污染。
- 边界：只做被动取证。**不注册域名、不改 DNS、不向死域发任何 HTTP 请求。**

## 第 0 步 · 找入口
App 侧「联系客服」通常来自一个配置接口（mine/user/home 命名空间）。静态面也可先定位：解 APK，`strings -a lib/arm64-v8a/libapp.so | grep -E 'chat/home|vavatar|customerService'`。

## 第 1 步 · 一发拿配置（零认证）
```bash
curl -sS --noproxy '*' -X POST \
  'http://<HOST>:<PORT>/new-pay-app/api/mine/v1/get-customer-service-link' \
  -H 'Content-Type: application/json' -d '{}'
# → 200 {"code":200,"msg":"success","data":{"customerServiceLink":
#    "https://www.<DEAD_DOMAIN>/client/chat/home.html?code=<TENANT_CODE>&vavatar=%s&vname=%s&order_id=%s"}}
```
判据：返回里出现**绝对 URL** + 静态租户码 + `%s` 占位符。占位符说明客户端会用用户数据填充（`vavatar` 头像、`vname` 昵称、`order_id` 订单号）。

稳定性校验（证明是配置写死而非按人下发）：
```bash
for i in 1 2 3; do
  for uid in '' '0' "$(openssl rand -hex 8)"; do
    curl -sS --noproxy '*' -X POST \
      "http://<HOST>:<PORT>/new-pay-app/api/mine/v1/get-customer-service-link?userId=$uid" \
      -H 'Content-Type: application/json' -d '{}' | md5sum
  done; sleep 3
done
```
6 发同 md5 → 与身份无关。

## 第 2 步 · 三源判定「域名真的脱手了」
```bash
D=www.<DEAD_DOMAIN>
# (a) DNS：两个独立 DoH，避免单源/代理污染
curl -sS --noproxy '*' "https://dns.google/resolve?name=$D&type=A"
curl -sS --noproxy '*' -H 'accept: application/dns-json' "https://cloudflare-dns.com/dns-query?name=$D&type=A"
#   {"Status":3,...} = NXDOMAIN

# (b) RDAP：注册局是否还有注册记录（关键，决定「可抢注」而不是「解析坏了」）
curl -sS --noproxy '*' -L -o /dev/null -w '%{http_code} %{url_effective}\n' "https://rdap.org/domain/<DEAD_DOMAIN>"
#   404 = 注册局无该域（.live 会 302 到 rdap.identitydigital.services）
#   对照：拿一个同 TLD 在役域跑同一条，必须 200 且含 "ns" 记录，证明工具链正常

# (c) CT 日志：证明它曾真实服役、何时停机
curl -sS --noproxy '*' "https://crt.sh/?q=%25.<DEAD_DOMAIN>&output=json" \
 | python3 -c 'import json,sys;[print(c["common_name"],c["not_before"],c["not_after"],c["issuer_name"]) for c in json.load(sys.stdin)]'
```

三态判读：
| 现象 | 结论 |
|---|---|
| NXDOMAIN + RDAP 404 + CT 有历史证书（最后 not_after 已过） | **曾服役 → 已注销 → 可被第三方抢注**（本条成立） |
| RDAP 有记录且 status=clientHold / pendingDelete / redemptionPeriod | 域仍归原主，只能等删除，**不能写「可接管」** |
| RDAP 有记录、status=active | 域名正常，NXDOMAIN 多为解析配置问题，线路 A 失败 |
| DNS 有解析 | 不悬空，收手 |

## 第 3 步 · 交叉证（把「笔误常量」排除掉）
- 只读查配置库（有只读库权限时）：`SELECT conf_tag,conf_value,create_time,update_time FROM <db>.system_conf_info WHERE conf_tag='customer_service_url';` 值与接口回显逐字节一致、且 update_time 在业务上线后 → 线上生效配置。
- 客户端静态面：`strings -a libapp.so | grep -F 'vavatar=%s&vname=%s&order_id=%s'`，与接口 URL 的查询串格式一致 → 证明 App 真的会用它并在 URL 上带用户数据。

## 影响
抢注该域的一方对所有 App 用户的「客服」入口有内容控制权，并可直接收到 App 自动拼接的 `vname`（昵称）/`vavatar`（头像 URL）/`order_id`（订单号），构成钓鱼与 PII 收集面。

## 常见误判 / 失败原因
1. 只做 `dig`/DoH 见 NXDOMAIN 就下「可注册」结论 —— 必须补 RDAP（有些域 NXDOMAIN 但仍在 redemptionPeriod）。
2. RDAP 用错端点：`.live`/`.xyz` 走 rdap.org 会 302 到具体注册局，`-L` 跟随后再看状态码；不跟随时看到的 302 不代表 200。
3. 代理污染：本机 TUN 下 DoH/RDAP 可能返回代理自己的答案，必须 `--noproxy '*'` 并做阳性对照域。
4. 把 `%s` 占位符当成坏配置 —— 它正是客户端填充点，是危害判定的关键证据。
5. 直接访问死域"看看还在不在" —— 无意义且越界；CT/RDAP 已足够定性。