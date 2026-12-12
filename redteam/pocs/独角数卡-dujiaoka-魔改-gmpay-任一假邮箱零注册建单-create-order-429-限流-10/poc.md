# dujiaoka + GMPay：匿名下单面 + GMPay 后台面取证口径（可复现）

## 适用与边界
- 目标为「独角数卡 dujiaoka（多为魔改，Laravel）+ GMPay 多链 USDT 支付中间件」组合：发卡站主域 + 收银台子域 `ppay.<domain>`。
- 本条只覆盖两件事：**① 下单面（零注册建单 + 限流观测 + 支付中转符解析）**，**② GMPay 后台面可达性判定**。
- 收银台数据面/`submit-tx-hash` 链上校验/零付款置单证否 → 见 KB#647；首页 goodsMsg 信息泄露与查单二要素 → 见 KB#730。不在此重复。
- **资金结论先摆明**：本条所有步骤都是「到建单/收银台为止」，没有任何一步能让资金实际到账。资金下发轴不可达（详见末节）。

## 前置条件
- 无需账号、无需登录、无验证码；只需一个可解析的 `gid`（首页 goodsMsg 或 /buy 页可选 SKU）。
- Cloudflare 前置可通；本机有代理时一律 `curl --noproxy '*' -sk` 直连，走本地代理会拿回错页/522。
- 自造一个假邮箱 + search_pwd 即可（**不要真实付款**）。

## 步骤 1：取表单与 _token（确认零验证码）
```bash
curl --noproxy '*' -sk -c cj.txt 'https://<shop>/buy/<gid>' -o buy.html
grep -oP 'name="_token" value="\K[^"]+' buy.html
grep -oE 'name="(gid|by_amount|email|search_pwd|payway)"' buy.html
```
判据：表单 `action=https://<shop>/create-order`，字段为 `_token / gid / by_amount / email / search_pwd / payway`，页面**无验证码、无登录要求**。
（实测字段值样例：gid=2, payway=14 为 USDT 通道。）

## 步骤 2：零注册建单（核心）
```bash
curl --noproxy '*' -sk -i -b cj.txt -X POST 'https://<shop>/create-order' \
 -H 'Referer: https://<shop>/buy/<gid>' -H 'Origin: https://<shop>' \
 -d '_token=<token>' -d 'gid=2' -d 'by_amount=1' \
 -d 'email=test@example.com' -d 'search_pwd=ProbePass2026' -d 'payway=14'
```
判据：`302 Location: https://<shop>/bill/<SN>`，`SN` 为 16 位 Base32（如 `6JM4RMTDRIJMNWGY`），订单归属 = 自造邮箱 → **匿名建单成立**。
- 限流：连发时命中 `429`，响应头 `x-ratelimit-limit: 10`、`retry-after: 15` → **下单接口 10 次 / 15s**。批量建单要按这个节奏，否则被 429 卡住（不是 WAF 拦截，等 15s 即可）。
- 失败常见原因：`419 Page Expired` = `_token` 与 cookie 非同一次会话（先 GET /buy 同 cookie jar）；`429` = 撞限流。

## 步骤 3：解析支付中转符（bill → pay-gateway → 收银台）
```bash
curl --noproxy '*' -sk 'https://<shop>/bill/<SN>' -o bill.html
grep -oE '/pay-gateway/[A-Za-z0-9_-]+/usdt/<SN>' bill.html
# 形如 /pay-gateway/L3BheS95aXBheQ/usdt/<SN>
echo 'L3BheS95aXBheQ=' | base64 -d # → /pay/yipay
```
判据：`pay-gateway/` 后第一段是 **base64 编码的通道路径**（`L3BheS95aXBheQ=` → `/pay/yipay`），第二段是币种（usdt），第三段是 SN。
跟随后应 302 到收银台：
```bash
curl --noproxy '*' -sk -L -o /dev/null -w '%{url_effective}\n' \
 'https://<shop>/pay-gateway/L3BheS95aXBheQ/usdt/<SN>'
# → https://ppay.<domain>/pay/checkout-counter/<tid>
# 实测：https://ppay.target167.example.com/pay/checkout-counter/l_tAO4FtYaYHMf-CfnSIFJY2
```
- 拿到收银台 `tid` 后，继续做数据面/零付款证否请看 KB#647（checkout-counter-resp、check-status、submit-tx-hash）。

## 步骤 4：GMPay 后台面可达性判定（多数目标在此止损）
```bash
curl --noproxy '*' -sk -i 'https://ppay.<domain>/admin/api/v1/orders'
# → 401 {"status_code":401,"message":"missing authorization header"}
# 同判：/admin/api/v1/auth/me、/keys、/chains、/stats、/settings 均 401
for p in /admin /admin/login /djadmin /dujiao; do
 curl --noproxy '*' -sk -o /dev/null -w "$p %{http_code}\n" "https://ppay.<domain>$p"
done
# → 全 404
```
判据：`/admin/api/v1/*` 全部返回 `401 missing authorization header`（带假 Bearer 则为 `invalid token`），且 `/admin`、`/admin/login`、`/djadmin`、`/dujiao` 等后台入口全 404 →
**GMPay 管理面无任何未鉴权入口**（无弱口令面、无后台会话可得、无签名密钥/证书可得）。
- 失败常见原因：把 `/admin/api/v1/*` 的 401 当成「路径不存在」是误判——401 恰恰说明路由存在且鉴权生效（保护有效），不是绕过点。

## 判据汇总
| 面 | 结果 | 判据 |
|-|-|-|
| 零注册建单 | 成立 (low) | POST /create-order 假邮箱 → 302 /bill/<16位SN> |
| 限流 | 10 次/15s | 429 + x-ratelimit-limit:10 + retry-after:15 |
| 支付中转 | 可解析 | pay-gateway/<base64(/pay/通道)>/usdt/<SN> → ppay 收银台 |
| 订单归属判定 | 需 email+search_pwd | 自造订单归属自造邮箱；本站查单加二要素（见 KB#730），无匿名 IDOR 可用 |
| GMPay 后台 | 不可入 | /admin/api/v1/* 全 401；/admin /djadmin /dujiao 全 404 |
| 伪造回调 | 不可行 | 置单依赖真实链上 USDT 到账（见 KB#647） |

## 资金结论（如实，勿写成成功）
- 本条做到的是「建单成立 + 收银台可达 + 后台面无入口」，**资金未实际到账**。
- 卡点：订单状态由 GMPay `submit-tx-hash` 做**链上真实交易校验**（假 hash 回 10038 manual payment verification failed）→ 必须真实向静态收款地址转 USDT；上游 yipay 回调强验签、GMPay 管理面不可入 → 无零付款置单路径。
- 落库口径：记「未成功：卡在需真实链上付款（GMPay 链上校验 + yipay 强验签 + GMPay admin 401/404）」，不得因 302/建单/收银台可达记为成功。
