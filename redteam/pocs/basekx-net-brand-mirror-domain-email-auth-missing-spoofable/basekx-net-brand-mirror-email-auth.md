# 品牌镜像域邮件认证缺失：先证归属与镜像，再判冒发，最后限定危害面

> 目标实例：basekx.net（运营方品牌镜像域，主站 https://www.basekx.com）
> 结论：根域邮件认证全缺失 ⇒ 可伪造 `From: *@basekx.net`；但因 apex 未被业务/邮件链路引用、真实发信子域 mail.basekx.net 防护齐全，危害限定为**品牌域冒发 + 钓鱼域名/落地页一致**。
> 通用 DNS 查询手法见知识库 `domain-email-auth-posture-spf-dmarc-missing-spoofable`（id 10111），本条只写它没有的两步：**归属/镜像鉴别** 与 **危害面限定**。

## 0. 为什么不能一上来就查 SPF

发现「主站之外还有一个同品牌 apex 域」时，有三种可能，处理方式完全不同：

| 可能 | 特征 | 结论 |
|---|---|---|
| 运营方自己的品牌镜像/白标域 | 同注册商、注册时间相近、同锁状态；页面/接口与主站字节一致 | 本条的完整结论成立 |
| 第三方停放/抢注/仿冒域 | 注册信息与主体无关、parking 页、静态克隆 | **不是目标的配置缺失**，最多写「存在第三方仿冒域」 |
| 主站旧域/跳转域 | 30x 跳到主站 | 冒发面存在但落地页会跳走，危害要下调 |

所以顺序固定：**归属 → 镜像 → 邮件认证 → 引用面**。

## 1. 归属证明（RDAP，注册局权威）

用注册局 RDAP，不要用 whois 摘要（摘要里的 status/registrar 常被二次加工）。

```bash
curl -s --noproxy '*' https://rdap.verisign.com/net/v1/domain/basekx.net \
  | python3 -m json.tool | grep -E 'ldhName|registration|expiration|registrar|Prohibited|nameserver'
curl -s --noproxy '*' https://rdap.verisign.com/com/v1/domain/basekx.com \
  | python3 -m json.tool | grep -E 'ldhName|registration|expiration|registrar|Prohibited|nameserver'
```

判据（本例）：

```
basekx.net : registrar GoDaddy.com, LLC (146)
             registration 2026-08-05T09:46:35Z
             expiration   2027-08-05
             status client{Delete,Renew,Transfer,Update}Prohibited
             NS cortney/jack.ns.cloudflare.com
basekx.com : 同注册商 (146)
             registration 2026-08-05T09:14:13Z   (相隔 32 分钟)
             expiration   2029-08-05
             status 同四项
             NS hans/isabel.ns.cloudflare.com
```

⇒ 同日相隔 32 分钟、同注册商、同锁状态集 = 同一运营方批量注册，**不是**第三方停放/抢注。

对手法补充：若注册商相同但间隔数月、或 status 只有 `active`（无 client*Prohibited），归属仍需另证（证书 SAN、页面客服邮箱后缀、备案主体）。控制权强度另可参考 `domain-epp-lock-missing-rdap-status-whitelabel-brand`。

## 2. 镜像性证明（字节哈希，不看"长得像"）

```bash
curl -s --noproxy '*' -D h_http.txt -o /dev/null http://basekx.net/          # 看 308 的 Location
curl -s --noproxy '*' https://basekx.net/       | sha256sum
curl -s --noproxy '*' https://www.basekx.com/   | sha256sum
curl -s --noproxy '*' -H 'version: 3.1.2' https://basekx.net/pro/p/app/conf     -o api_conf.out     -w '%{http_code} %{size_download}\n'
curl -s --noproxy '*' -H 'version: 3.1.2' https://www.basekx.com/pro/p/app/conf -o api_conf_www.out -w '%{http_code} %{size_download}\n'
sha256sum api_conf.out api_conf_www.out
```

判据：
- `http://` 308 → `https://basekx.net`（落在自身 apex，**不是** 302 到主站）；
- 首页 sha256 与主站一致；
- 至少一个 `/pro/p` 公开 API 的响应字节与主站一致（说明同一后端，不只是静态克隆）。

本例：首页均 7273B / `sha256 0f5e8528…f66535`；`/pro/p/app/conf` 均 200 / 3925B / `application/json` / `sha256 5ede4276…233964`。
证书：`CN=basekx.net`，`SAN basekx.net/*.basekx.net`，issuer Google Trust Services WE1（Cloudflare Universal SSL）；对照主站用 Let's Encrypt YR1 —— 不同证书不构成反证，Cloudflare 按 zone 自动签发。

## 3. 邮件认证面（要点，细节见 id 10111）

```bash
NS=$(dig +short NS basekx.net @1.1.1.1 | head -1)   # cortney.ns.cloudflare.com.

dig +time=6 +tries=2 +norecurse @$NS TXT basekx.net        +noall +comments +answer
dig +time=6 +tries=2 +norecurse @$NS MX  basekx.net        +noall +comments +answer
dig +time=6 +tries=2 +norecurse @$NS TXT _dmarc.basekx.net +noall +comments
for s in default s1 google mail ses selector1 selector2 dkim k1 \
         cloudflare-1 amazonses sendgrid resend; do
  printf '%-12s ' "$s"; dig +time=4 +tries=1 +short @$NS TXT $s._domainkey.basekx.net
done
dig +short @$NS CAA basekx.net
dig +time=4 +tries=1 +short @$NS TXT _mta-sts.basekx.net
dig +time=4 +tries=1 +short @$NS TXT _smtp._tls.basekx.net
# 阴性对照（防泛解析）：随机名应 NXDOMAIN 且 flags 含 qr aa
dig +time=4 +tries=1 +norecurse @$NS TXT zz9rand-q.basekx.net +noall +comments
```

本例实测：

```
TXT  basekx.net            → status: NOERROR, flags: qr aa, ANSWER: 0   (无 v=spf1)
MX   basekx.net            → status: NOERROR, ANSWER: 0                 (不收信)
TXT  _dmarc.basekx.net     → status: NXDOMAIN
default/s1/google/mail/ses._domainkey.basekx.net → 全部 NXDOMAIN
_mta-sts / _smtp._tls      → NXDOMAIN ; CAA → NOERROR 无 answer
```

判据：`NOERROR + ANSWER:0 + AUTHORITY 有 SOA` = NODATA（记录确实不存在）；`NXDOMAIN` = 名字不存在。二者都可作「缺失」，**超时/SERVFAIL 不行**。有 TXT 但无 `v=spf1` 前缀仍等于无 SPF。

## 4. 危害面限定（必做，否则一定写过头）

### 4a. 对照真实发信子域

```bash
dig +short @$NS TXT mail.basekx.net
dig +short @$NS TXT _dmarc.mail.basekx.net
dig +short @$NS TXT mail._domainkey.mail.basekx.net
dig +short @$NS MX  mail.basekx.net
```

本例：`mail.basekx.net` TXT `v=spf1 include:spf.email.engagelab.com -all`；`_dmarc.mail.basekx.net` `v=DMARC1;p=reject;…`；`mail._domainkey.mail.basekx.net` 有 RSA 公钥；MX `mx1.engagelab.com`。
对照 `basekx.com`：SPF `include:amazonses.com ~all` + DMARC `p=quarantine`，MX 为 SES inbound。

⇒ 缺口只在该 apex 镜像域，**属于遗漏而非整体设计**；且既有事务邮件走 mail.basekx.net，**不受影响**。

### 4b. 查引用面，确认 apex 是否被业务链路使用

```bash
grep -rIl 'basekx\.net' <本次任务全部产物目录>          # 先看命中文件
grep -rIo 'href="[^"]*basekx\.net[^"]*"\|src="[^"]*basekx\.net[^"]*"' <产物目录>   # 只看真正的引用
grep -rIo '[A-Za-z0-9._%+-]@basekx\.net' <产物目录> | sort -u                      # 看发件地址后缀
grep -rIo '@mail\.basekx\.net' <产物目录> | sort -u                                # Message-ID / 发件域
```

本例：apex `basekx.net` 只出现在 5 份邮件原文/邮箱 API 与 CT 记录里；邮件内 `basekx.net` 字符串全部是 `Basekx@mail.basekx.net` 与 `Message-ID ...@mail.basekx.net`，**无任何 href/src 指向 https://basekx.net**；前端 bundle（多份 chunk）中 0 次。⇒ apex 当前不是业务落地域。

若 grep 出 href/src 引用，结论要升级为「用户会点开官方邮件中的镜像域链接」，需另核该链接可达性与登录态行为。

## 5. 判据汇总

| 项 | 成立条件 | 本例 |
|---|---|---|
| 归属 | RDAP 同注册商 + 注册时刻相近 + 同 status 集 | ✅ 相隔 32 min / GoDaddy / 四项 client*Prohibited |
| 镜像 | 首页 + ≥1 个 API 响应 sha256 与主站完全一致；30x 不跳主站 | ✅ 两个哈希均一致；308 → 自身 |
| 冒发面 | apex 无 `v=spf1` + `_dmarc` NXDOMAIN/NODATA + 常见 DKIM selector 全空 | ✅ 三项全中 |
| 危害面 | 发信子域是否已加固；apex 是否被 href/src 引用 | ✅ 子域 -all/p=reject/DKIM；apex 0 引用 ⇒ 限品牌域冒发 |

结论口径：**任意第三方 MTA 可把 `From:` 写成 `*@basekx.net`，收件方无 SPF/DKIM/DMARC 依据拦截；由于该域是品牌完整可用镜像，钓鱼邮件的发件域名与落地页域名完全一致，可信度显著高于随机域。** 不构成「既有注册/提币/验证码通知邮件可被冒发」。

## 6. 证伪条件

1. apex 存在 `v=spf1 … -all` 且 `_dmarc` 为 `p=reject/quarantine`（本例两项均缺，故成立）；
2. RDAP 显示注册商/注册时刻与主域无明显关联，或页面为 parking/静态克隆 ⇒ 归属结论作废；
3. 首页或 API 哈希与主站不一致、30x 跳主站 ⇒ 不是可用镜像，危害下调；
4. 该区有 wildcard（随机名有答案）⇒ 全部 NXDOMAIN 判定作废重做。

## 7. 失败/误判常见原因

| 现象 | 原因 | 处理 |
|---|---|---|
| RDAP 返回空体/字段缺失 | 走了系统代理或 TUN 被中间层改写 | 一律 `--noproxy '*'` 直连，换注册局端点重试 |
| 两域名页面"看起来一样" | 只肉眼比对，没比哈希 | 必须 `sha256sum` 且比 API 响应，不只比 HTML |
| 子域有 SPF 就以为 apex 也有 | DNS 记录按区/名字生效，父子不继承 | apex 与 `mail.` 必须分别查 |
| 只查 apex 就写"事务邮件可被冒发" | 没查真实发信子域与模板引用面 | 必做 4a/4b |
| 单次 dig 无输出记为"无记录" | IPv6 超时 / 递归负缓存 | 直连权威 NS + 公共解析器/DoH 交叉，超时≠不存在 |
| Cloudflare 下两个域证书 issuer 不同 | Universal SSL 按 zone 独立签发 | 不是归属反证 |

## 8. 原始取证（2026-11-18 14:25–14:40 UTC，只读）

产物：`rdap_basekx.net.json`、`rdap_basekx.com.json`、`h_http.txt`（308 → https://basekx.net）、`h_https.txt`（200/7273B/`last-modified: Mon, 16 Nov 2026 03:31:32 GMT`）、`body_https.html`、`idx_www.html`、`api_conf.out`、`api_conf_www.out`。
全程未发送任何邮件、未注册或修改任何域；「可冒发」由记录缺失与协议语义判定，不依赖投递结果。