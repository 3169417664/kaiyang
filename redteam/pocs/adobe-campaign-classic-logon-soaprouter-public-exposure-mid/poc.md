# Adobe Campaign Classic 营销实例：Web 控制台与 SOAP router 公网匿名暴露

> 适用：目标组织自建（或 Adobe 托管 MID）的 Adobe Campaign Classic 营销/投递体系，
> 主机名常见 `m.<域>` / `t.<域>` / `mail.<域>`。零凭据即可完成全部判据。

## 前置条件
- 目标主机 443 公网可达，无需账号 / Cookie / Token。
- 必须用**目标所在地区出口 IP + 真实浏览器指纹**（本次 curl_cffi 0.17.0 `impersonate=chrome131`，
  region-ES 西班牙住宅出口）。出口不对会被边缘 WAF 直接给 403 / 挑战页。
- 本机若挂 HTTP 代理或 fake-ip（Clash/mihomo），curl 必须 `--noproxy '*'`，否则代理页会造出假 200/假 404。
- 只发只读 GET，≥2s/请求。

## 0) 先用 DNS 判产品与实例类型（成本最低、最硬的归属证据）
```bash
dig +short MX <域>
# 期望：10 inbound.campaign.adobe.com.
#   说明该域走 Adobe Campaign 投递体系（Adobe 托管收信 / 反弹地址）

dig +short CNAME m.<域>
# 期望：<org>-mid-prod1-<...>.<region>.elb.amazonaws.com.
#   Mid-Sourcing 实例，跑在 AWS ELB 上

dig +short CNAME t.<域>
```
判据：**MX 指向 campaign.adobe.com + CNAME 落到 *-mid-prod*.elb.amazonaws.com ⇒ 自建 ACC MID 营销实例**。
这一步不依赖任何页面内容，页面被 WAF 挡住也能先定性。

## 1) Web 控制台登录页（第一个认证面）
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
curl -sS --noproxy '*' -A "$UA" -o logon.html -D - \
     "https://m.<域>/nl/jsp/logon.jsp"
```
判据（四条同时成立）：
1. `HTTP/1.1 200`，`Content-Length: 2978`（±少量，取决于皮肤）；
2. `Server: Apache`；
3. 正文 `<title>Adobe Campaign Classic login</title>`；
4. 表单 `action="/nl/jsp/logon.jsp"`，含 `login` / `password` 字段，
   以及 `<a href="/nms/imslogin.jssp">`（Sign-in with an Adobe ID）。

再发一次 `t.<域>` 同路径：同样 200/2978B ⇒ 同一 ELB 后面的多台营销主机都暴露控制台。

**价值**：该控制台管理投递任务、订阅者/联系人（recipient）表 —— 对"批量真实客户邮箱"这类目标，
它就是数据面的入口，而不是普通钓鱼页。

## 2) SOAP API servlet 存活（第二个认证面，真正要评估的入口）
```bash
curl -sS --noproxy '*' -i "https://m.<域>/nl/jsp/soaprouter.jsp"
```
判据：`HTTP/1.1 405`，87 字节正文：
`This servlet handles SOAP calls. As such it must be called using the HTTP POST method.`

⇒ `soaprouter.jsp` 已部署且**匿名可达**。ACC 的所有 API 调用（`xtk:*` / `wom:*` / `nms:*`，
如 `session.login`、`queryDef`、`persist`）都走这一个 servlet；真正要评估的是它的 POST 面
（需要 session token 才会返回业务数据，未登录时应先被认证拦）。

## 3) 阴性对照（避免把"根目录没有东西"当成"服务不存在"）
```bash
curl -sS -o /dev/null -w '%{http_code} %{size_download}\n' "https://m.<域>/"
# 404 236B（Apache 默认页）—— 根无内容，认证面只在 /nl/jsp/
curl -sS -o /dev/null -w '%{http_code} %{size_download}\n' "https://m.<域>/r/?id=000000000"
# 404 48B —— 跟踪像素端点未配置
```

## 4) 版本判定：拿不到 build 就不要套 CVE
`logon.jsp` **不含版本串**。在拿到 acc build 号之前，不要套用 Adobe Campaign 的 SSRF / 越权 /
注入类 CVE（版本不对等于白打，且会产生大量无效请求）。
可尝试的取版本途径：
- 登录页引用的静态资源路径 / `?version=` 参数；
- `/r/` 跟踪端点与 `/nl/jsp/*` 其它 jsp 的 404 差异；
- POST `soaprouter.jsp` 的异常回显（无 token 时通常先返回认证错误，不会给栈）；
- `nms/imslogin.jssp`（Adobe ID 登录）跳转里的 tenant/client 标识。

## 5) 不要做的事
- **不要口令爆破**：ACC 自带账户锁定策略，且这是生产营销系统，误锁影响业务。
- 不要在未取到 build 号时把 ACC 的 Nday 往上一套就走。
- 不要把 `405` 当成"不存在"—— 405 恰恰证明 servlet 活着。

## 失败时的常见原因
| 现象 | 原因 / 处理 |
|---|---|
| 403 + `_Incapsula_Resource` / incident 页 | 边缘 WAF（Imperva 等）拦。换目标地域住宅出口 + Chrome 指纹 |
| 200 但正文是挑战页/自家 WAF 页 | 看 `Content-Type` 与 `<title>`，别把拦截页当成功 |
| 本机有代理却拿到奇怪 200/404 | 必须 `--noproxy '*'` |
| 405 但正文不是 "This servlet handles SOAP calls…" | 可能是别的产品撞了同路径，回到第 1 步重新确认指纹 |
| 登录页 200 但无 title / 表单结构不同 | 皮肤被改或不是 ACC 控制台，用 CNAME/MX 复核 |

## 结论口径
"公网匿名暴露 ACC Web 控制台登录页 + SOAP router 存活，且 DNS 证据坐实为自建 MID 营销实例"
= 一个**独立的管理/认证面被暴露到公网**（medium）。它不是直接的数据泄露，
但它是营销邮件基础设施（订阅者/联系人全量邮箱）唯一的管理入口，
应列为需要账号口令面评估与口令策略审计的重点资产。