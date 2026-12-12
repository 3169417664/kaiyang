# 镜像/克隆站 SSR 层改写 301 Location：支付入口与 Web3 入口被指向运营方自有域

## 一句话

`www.ouyigw.kim`（OKX 官网服务端镜像/白标克隆）的 okfe SSR 渲染层对 `/en-eu/pay` 与 `/en-eu/web3` 返回 301 时，
把官方 Location（`my.okx.com` / `web3.okx.com`）改写为运营方自有域 `my.ouyigw.kim` / `web3.ouyigw.kim`。
改写发生在 SSR（响应带 `x-render-type` / `x-brokerid` / `x-okfe-serverless-traceid`），且是**按路由选择性替换**
（同域 `/en-eu/markets` 的 301 仍为相对路径 `/en-eu/markets/prices`，与官方逐字一致），**不是 CDN 全局 Location 重写**。

## 前置条件

- 零凭据 / 零 Cookie / 零 Token，全程只读 GET。
- 需同时能访问镜像站与官方站（**同一出口 IP、同一 Accept-Language、同一 Accept**，只换域名 —— 否则 A/B 不可比）。
- 桌面 Chrome UA + `Accept-Language: zh-CN,zh;q=0.9,en;q=0.8`，以稳定命中 `/en-eu` 分支。
- `curl --noproxy '*' --http2 --compressed` 直连；串行间隔 ≥3s。

## Step 0：先排除反爬挑战页

镜像站前置阿里云 WAF，命中挑战页时响应约 **8233B** 且含 `alicfw_gfver` / `parm_0` / `onload="check()"`。
出现即视为**作废响应**，重试或换出口后再判。

## Step 1：主判据 A —— `/en-eu/pay`

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
C=(--noproxy '*' --http2 --compressed -sk -m 20 -A "$UA" -H 'Accept-Language: zh-CN,zh;q=0.9,en;q=0.8')
curl "${C[@]}" -D pay.hdr -o pay.body "https://www.ouyigw.kim/en-eu/pay"
cat pay.hdr; cat pay.body
```

实测：

```
HTTP/2 301
location: https://my.ouyigw.kim/pay
content-length: 41
x-render-type: undefined
x-brokerid: 0
x-okfe-serverless-traceid: 7100145003035570003

Redirecting to https://my.ouyigw.kim/pay.
```

## Step 2：A/B 官方基线（**缺这步不能归因**）

同一 UA / Accept-Language，只把域名换成 `www.okx.com`：

```bash
curl "${C[@]}" -D okx_pay.hdr -o okx_pay.body "https://www.okx.com/en-eu/pay"
```

实测：

```
HTTP/2 301
location: https://my.okx.com/pay
content-length: 38

Redirecting to https://my.okx.com/pay.
```

**差异仅为域名子串**：`my.okx.com` → `my.ouyigw.kim`，38B → 41B（差 3B 恰等于域名长度差），其余逐字符相同。
⇒ 排除「路径不同导致路由不同」的可能，差异确属本站 SSR 改写。

## Step 3：主判据 B —— `/en-eu/web3`

```bash
curl "${C[@]}" -D web3.hdr -o web3.body "https://www.ouyigw.kim/en-eu/web3"
curl "${C[@]}" -D okx_web3.hdr -o okx_web3.body "https://www.okx.com/en-eu/web3"
```

实测：

| 站点 | 状态 | Location | 体积 |
|---|---|---|---|
| 镜像 `/en-eu/web3` | 301 | `https://web3.ouyigw.kim/` | 40B |
| 官方 `/en-eu/web3` | 301 | `https://web3.okx.com/` | 37B |

差异同样仅域名子串。

## Step 4：证明改写发生在 SSR 层而非 CDN

1. 两个 301 响应头都带与 200 页**同一套 okfe SSR 头**：`x-render-type: undefined`、`x-brokerid: 0`、
   `x-okfe-serverless-traceid`、`x-readtime`、`aliyungf_tc`。
2. **选择性**：同域 `GET /en-eu/markets` 的 301 仍为相对路径 `/en-eu/markets/prices`（与官方基线逐字一致）
   ⇒ 不是边缘层统一改 Location，而是 SSR 应用按路由替换域名。

## Step 5：落点可达性（DNS 实测，别靠推测）

```bash
for h in my.ouyigw.kim web3.ouyigw.kim zzz-random-114454.ouyigw.kim; do
  echo "== $h"; dig +short @8.8.8.8 "$h"; dig +short @1.1.1.1 "$h"
done
```

实测：

| 域名 | 结果 |
|---|---|
| `my.ouyigw.kim` | 8.8.8.8 与 1.1.1.1 双解析器均 **NXDOMAIN**（ancount=0） |
| `zzz-random-114454.ouyigw.kim`（随机对照） | 双解析器 **NXDOMAIN** ⇒ 排除泛解析 |
| `web3.ouyigw.kim` | NOERROR / ancount=2 → **170.33.96.18**（与 `www.ouyigw.kim` 同 IP、同一阿里云 DDoS 回源 CNAME） |

判读：支付入口跳转当前指向**不解析主机**（链路未完成部署或已被撤下），但 SSR 侧改写代码仍在生效，
该域一旦注册即自动落地；因目标无解析，无法进一步取 OPTIONS / 鉴权契约，本项不主张后续利用。

## 判据汇总

| # | 判据 | 通过条件 |
|---|---|---|
| 1 | 镜像 `/en-eu/pay` 301 | `location: https://my.ouyigw.kim/pay`，带 okfe SSR 头 |
| 2 | 官方同路径 301 | `location: https://my.okx.com/pay`，除域名外逐字符相同 |
| 3 | 镜像 `/en-eu/web3` 301 | `location: https://web3.ouyigw.kim/`；官方为 `https://web3.okx.com/` |
| 4 | 选择性改写 | `/en-eu/markets` 的 301 仍为相对路径，与官方一致 |
| 5 | 落点 | `my.` NXDOMAIN（随机对照同 NXDOMAIN）；`web3.` 解析到与主站同 IP |

## 误判排除（必读）

- **页脚 Web3 注入不重复计入**：`aria-label="Web3"` 的 href 在 18/21 个 SSR 页统一指向 `https://web3.ouyigw.kim/`，
  官方同位置为 `https://web3.okx.com/` —— 这与本条同属 SSR 注入面，已被既有条目（克隆站运营方注入判定）覆盖；
  本条的**新增部分只是 301 Location 改写**，页脚部分仅作「注入目标已从旧域 `web3.zhgwexpouy.net` 漂移到
  `web3.ouyigw.kim`」的时间维度增量记录。
- **不要把官方基础设施当运营方资产**：`static.jingyunyilian.com` 出现在**官方** `www.okx.com/en-eu/vip` 的
  `cdnBackupList`；`www.ouchyi.support` 出现在**官方** `/zh-hans/pay` 的 `mainDomain` / `innerDomain`。
  这两个是 OKX 官方基础设施，凡以「运营方自有业务承载域」为前提的推论须先复核。
- **收款地址替换 / 邀请码注入已在既有条目证伪**：两站 HTML/JS 的 BTC、ETH、TRX 地址逐条一致；
  `inviteCode|affiliate|refCode|referral|promoCode` 零命中。不要凭本条升级成「资金地址被替换」。
- **不是可被第三方利用的开放重定向**：Location 目标由服务端硬编码，请求方无法控制；应表述为
  「服务端跳转劫持面 / 运营方注入面」，不要报成 open redirect。

## 常见失败原因

1. **命中挑战页**（≈8233B 且含 `alicfw_gfver` / `parm_0` / `onload="check()"`）→ 响应作废，重试或换出口。
2. **未带桌面 UA 或 Accept-Language** → 落到其它 locale 分支，没有 `/en-eu` 的 301。
3. **走 mitm/平台代理** → TLS EOF 或响应被改写，得到全阴性假结论；必须 `--noproxy '*'`。
4. **只打镜像不打官方** → 无法证明是「改写」而不是「路由不同」；A/B 是同 UA、同语言、同 Accept、只换域名。
5. **只凭 301 就断言漏洞** → 先确认官方基线的 Location 是 `my.okx.com` / `web3.okx.com`；若镜像也指向官方域，本条不成立。
6. **把 NXDOMAIN 当「站点已死」** → NXDOMAIN 只说明跳转落地域尚未注册/未解析，SSR 改写本身仍生效。

## 危害与定级

访客在钓鱼/白标站点点「买币/充值 → pay」或「Web3」时，会被 **301 到运营方自有域**而非 OKX 官方域，
构成把访客从「可信镜像壳」导向运营方自有承载域的服务端跳转劫持面；`my.ouyigw.kim` 当前未解析说明该链路
尚未完成部署（或已撤下），但 SSR 侧改写代码仍在生效，一旦该域注册即自动生效。定 **medium**：
不可被第三方直接利用、当前落点不可达，属基础设施归因与钓鱼面证据，而非可直接变现的漏洞。