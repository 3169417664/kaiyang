# 悬空 CNAME → 已易手的第三方在售停放域（parked/forsale 型子域接管）

> 与 **NS 委派型接管**（kb#28751，查子域级 NS 委派 + NS1 zone 认领）是两条**不同**路径。
> 本条查的是：父区仍下发 CNAME，但 **CNAME 目标域名的控制权已经不在目标方手里**。
> 只扫 "CNAME 指向的托管平台是否存在未认领资源"（GitHub Pages / S3 / Heroku 那套）会整片漏掉这一类。

## 原理

父区（apex 在自己账下的权威 DNS，如 Cloudflare）保留着一条历史 CNAME：

```
sub.<apex>. 300 IN CNAME <random>.<thirdparty-domain>.
```

而 `<thirdparty-domain>` 已经**过期被他人重新注册**或**被原持有人放弃/转卖**，落到域名交易商的停放体系
（Afternic → GoDaddy，NS = ns1/ns2.afternic.com，SOA 指向 ns1.afternic.com，serial 常为 1），
并在 AWS Global Accelerator 等云 anycast 上做**泛解析**：任意 `<random>.<thirdparty-domain>` 都能解析。

后果：
1. 该品牌子域的**页面内容与跳转目标由域名买家/停放商决定**（当前实证：按 Host 生成 lander，307 跳
   `forsale.godaddy.com/forsale/<品牌子域>`），是现成的品牌钓鱼载体（真实品牌 + 真实子域 + 在售页）。
2. 谁买下 `<thirdparty-domain>` 就能用自己的 DNS 任意改写 `<random>.<thirdparty-domain>` 的指向，
   从而**完全控制**该品牌子域的页面内容。
3. 目标方对此**无法自行修复**（改的是别人域名的解析），只能删掉自己区里的那条 CNAME。

注意区分两种情形：
- **过期域抢注（expired domain takeover）**：域名过期后被他人抢注 —— 通常伴随 WHOIS 断档。
- **控制权已脱手的悬空委派（本案）**：域名**未过期**（Registry Expiry 仍在未来），但 Creation Date 晚于
  目标业务上线时间、注册商与 NS 全部换成第三方交易停放体系 —— **判断依据是"控制权"不是"有效期"**。

## 前置

- 零账号 / 零凭据 / 零 Cookie；全程**只读**。
- 能出网：公共 DNS（8.8.8.8 / 1.1.1.1）、TCP 43（whois）、80/443。
- `curl` 一律 `--noproxy '*'` 直连（走 mitm 代理会改写响应或 TLS EOF → 假阴性）。
- 串行、≥2s/发；DNS 数量控制在 ~20 发内，对目标子域只发 3 条左右。
- **硬边界**：不注册 / 不竞价 / 不认领该域名，不做任何 DNS 或 Cloudflare 记录变更，
  不深入第三方站点路径（只取 headers 与 307 Location）。读到「第三方内容已在服务」即止。

## 复现（六步，缺一不可）

```bash
SUB='<sub>.<apex>'                 # 例 demo.upay.ink
APEX='<apex>'                      # 例 upay.ink
TD='<cname 指向的第三方域>'          # 例 paye.cc
HASH='<cname 里的随机标签>'          # 例 q89qgrqh

# ── ① DNS 链：必须问父区权威 NS，不能只问递归解析器 ──────────────
dig +short NS "$APEX"                          # 先取父区 NS，例 brett.ns.cloudflare.com / brynne...
dig +noall +answer @<parent_ns> "$SUB" CNAME
#   命中：demo.upay.ink. 300 IN CNAME q89qgrqh.paye.cc.
dig +noall +answer "$SUB" CNAME                # 递归侧对照（两路一致才排除本地缓存/污染）
dig +noall +answer "$APEX" NS                  # 佐证：该 CNAME 由目标自己的区下发，不是旁观者记录

# ── ② CNAME 目标落到谁的网：A + PTR ─────────────────────────────
dig +noall +answer "$HASH.$TD" A
#   命中：76.223.54.146 / 13.248.169.48
dig +short -x 76.223.54.146
#   命中：a904c694c05102f30.awsglobalaccelerator.com  ⇒ 云 anycast，非目标自有基础设施

# ── ③ registry whois：域名是否还在目标手里 / 何时易手 ────────────
python3 - <<'PY'
import socket
def whois(server, q):
    s = socket.create_connection((server, 43), timeout=20)
    s.sendall((q + "\r\n").encode())
    buf = b""
    while True:
        c = s.recv(4096)
        if not c: break
        buf += c
    s.close()
    return buf.decode("utf-8", "replace")
for line in whois("whois.nic.cc", "domain paye.cc").splitlines():   # 换成目标后缀的 registry whois
    if any(k in line for k in ("Creation Date", "Updated Date", "Registry Expiry",
                               "Registrar:", "Name Server", "Domain Status")):
        print(line)
PY
#   命中形态（本案）：Creation Date 2026-07-01T12:07:08Z / Registry Expiry 2027-07-01
#                    Registrar: NameCheap, Inc. / NS: NS1.AFTERNIC.COM / NS2.AFTERNIC.COM
#   关键读法：Creation Date 晚于目标业务上线时间 ⇒ 不是"原域名"，是别人新注册的同名域

# ── ④ registrar whois：注册人是否与目标方有关联（四族对照）────────
#   手法同 ③，target = whois.namecheap.com，问题串 "paye.cc"
#   命中形态（本案）：
#     Registrant Organization: Privacy service provided by WITHHELD FOR PRIVACY LLC
#     Registrant Email: <32-hex-hash>.protect@withheldforprivacy.com
#     Admin / Tech 同为隐私代理；Name Server: ns1.afternic.com / ns2.afternic.com
#   判据：组织 / 邮箱 / 地址 / NS 四个字段族全部与目标方零关联 ⇒ 排除目标或关联方仍持有
#   （隐私代理本身不是结论，只是"看不到关联"；必须四族一起看，尤其 NS 已换成交易停放体系）

# ── ⑤ 停放/在售域指纹（四件套，快筛）───────────────────────────
dig +noall +answer "$TD" SOA
#   ns1.afternic.com. dns.jomax.net. 1 28800 7200 604800 86400   ← Afternic = GoDaddy 域名交易市场，serial=1 即新建停放区
dig +noall +answer "$TD" MX     # 0 .                     停放域不收信
dig +noall +answer "$TD" TXT    # "v=spf1 -all"           典型停放域不发信
dig +short zz9q8w7ert."$TD" A   # 76.223.54.146 / 13.248... 随机子域也解析 ⇒ 泛解析，任意 $HASH 都由停放服务应答

# ── ⑥ 内容控制权实证（三步）──────────────────────────────────
# 6a) 按 Host 分叉的待售着陆页（不跟随跳转）
curl -sS -D - -o /dev/null "http://$SUB/lander"
#   HTTP/1.1 307 Temporary Redirect
#   Location: https://forsale.godaddy.com/forsale/demo.upay.ink?<三个 utm/traffic 参数>
#     └ 参数值实测为 parkedpages / x_corp_tdfs-daslnc_base / TDFS_DASLNC
#   ※ 注意：原始抓包里第一个 utm 参数名被记录管道的一个字符串替换规则污染成了无关命令文本，
#     回看材料时不要当成真实参数名；判据只看 Location 前缀与 /forsale/<SUB> 段是否随 Host 变化

# 6b) 同一停放模板（两主机根路径逐字节相同）
curl -sS "https://$TD/" | md5sum ; curl -sS "http://$SUB/" | md5sum
#   均 e89f75f918dbdcee28604d4e09dd71d7（114B，正文仅 <script>window.onload=function(){window.location.href="/lander"}</script>）

# 6c) 停放平台指纹 + TLS 归属
curl -sS "https://$TD/lander" | head -c 400
#   200/709B, Server: openresty
#   window.LANDER_SYSTEM="CP" ; window._trfd.push({ap:"parking"})
#   静态资源 img1.wsimg.com/parking-lander/static/js/main.*.js   ← GoDaddy 停放 SPA
openssl s_client -connect 76.223.54.146:443 -servername "$TD" </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -issuer
#   subject=CN=paye.cc ; issuer=C=US,O=GoDaddy.com,CN=GoDaddy TLS Intermediate CA DV - R1v1 ; Verify return code: 0 (ok)
openssl s_client -connect 76.223.54.146:443 -servername "$SUB" </dev/null 2>&1 | grep -E 'unrecognized name|alert'
#   tlsv1 unrecognized name / SSL alert number 112
#   ⇒ 该 443 只有停放域的 vhost，目标从未为 $SUB 在这台主机部署过任何内容（HTTPS 面同样落在第三方）
```

## 判据表

| 现象 | 结论 |
|---|---|
| 父区权威 NS 直接回 `CNAME <hash>.<thirdparty>`，递归侧同值 | 悬空 CNAME 由**目标自己的区**下发，非缓存/旁观者记录 |
| `<hash>.<thirdparty>` A 记录 PTR 为云 anycast（`*.awsglobalaccelerator.com` 等） | 承载方不是目标自有基础设施 |
| registry whois：Creation Date 晚于目标业务上线、Registrar 为陌生注册商、NS 换成交易停放 NS | **控制权已转移**（不是过期抢注，是他人新注册同名域） |
| registrar whois：隐私代理注册人 + 组织/邮箱/地址/NS 四族与目标零关联 | 排除目标或关联方仍持有 |
| SOA = `ns1.afternic.com`（serial=1）+ MX `0 .` + TXT `v=spf1 -all` + 随机子域泛解析 | 域名处于**交易停放 / 在售**状态 |
| `/lander` 307 → `forsale.godaddy.com/forsale/<品牌子域>` | 该品牌子域已被标价出售，页面按 Host 生成 |
| 两个主机根路径 md5 逐字节相同 + `LANDER_SYSTEM="CP"` / `_trfd.push({ap:"parking"})` | 内容是停放模板，不是目标应用 |
| 同 IP 用 `-servername <SUB>` 握手 → `unrecognized name` / alert 112 | 目标从未在该主机部署 HTTPS 内容 |

**①+③+⑤+⑥ 全成立 ⇒ 悬空 CNAME → 第三方在售停放域，品牌子域内容控制权已脱手。**

## 定级口径（诚实声明）

- **medium（本案）**：影响限于**品牌子域的页面内容与跳转目标**；未取得源站/后端/账号的任何控制；
  未演示真实受害者 Cookie 外泄或凭据回传。
- 升 high 的条件（须另外实证，不能凭推理）：目标在父域作用域下发了 `Domain=<apex>` 的会话 Cookie，
  且实证该 Cookie 会随风向该子域的请求外发（本条目未做，仅列为待验放大项）。
- 另一条常被误升的项：域名"未过期"不等于"没失守" —— 见上方两条路径的区别。

## 证伪条件（先写下来再打，避免自我说服）

满足任一条即判**不成立**：
1. `<thirdparty>` 的 whois 组织/邮箱/NS 指向目标方或其关联账号；
2. 两个主机根路径 md5 不同，或 `/lander` 的跳转目标**不按 Host 分叉**（不随 `<SUB>` 变化）；
3. registry whois 的 Creation Date 早于目标业务上线，且 Registrar/NS 未变更（域名仍在原持有人手里，
   只是指向了停放商 —— 属"配置粗糙"，不是接管面）。

## 失败 / 误判的常见原因

1. **只问递归解析器，不问父区权威 NS** —— 看到的是缓存，看不到真实 CNAME；必须 `dig @<parent_ns>`。
2. **只看"域名没过期"就判否** —— 本类核心是控制权：Creation Date 在目标上线之后 + 注册商/NS 换成
   第三方交易停放体系，就是已经不在了。
3. **看到 CNAME 指向 Cloudflare/Akamai/Fastly/CDN 就判"正常"** —— 要问的是"这个被指向的域名还归谁"，
   不是"它是不是 CDN"。
4. **把停放页当成目标方的占位页** —— 必须凑齐四件套（`forsale.godaddy.com/forsale/<SUB>` 307 +
   `LANDER_SYSTEM`/`parking` 指纹 + 根路径 md5 相同 + 随机子域泛解析），只看"页面能打开"必误判。
5. **只测 HTTP 不测 TLS** —— 停放 IP 常常只给停放域签证书，`-servername <SUB>` 会 `unrecognized_name`，
   这条本身就是"目标未在该主机部署内容"的硬证据，漏掉等于少一条判据。
6. **走平台/本地 mitm 代理** —— 响应被改写或 TLS EOF，产生全阴性假结论；一律 `--noproxy '*'`。
7. **对着停放域做目录枚举/深挖** —— out-of-scope 第三方，且无意义；拿到 headers 与 307 Location 就够。

## 交叉引用

- kb#28751：**NS 委派型**子域接管（父区对子域单独下发 NS → 第三方 DNS 免费认领 zone）。两条路径互补，
  完整的子域接管自查应同时跑：`CNAME 指向的域名归属` + `子域级 NS 委派`。
- 同任务其他面（均同目标）：kb#29072（/open/auth/* Turnstile 服务端未校验）、kb#29087（商户 appId
  存在性 oracle）、kb#29083（匿名邮件验证码下发）、kb#29178（api-test Swagger 全量规格泄露）。

## 处置建议（给防守方）

1. 删除父区中该条 CNAME（或改指到自有仍在服务的资源）；
2. 全量巡检：把所有 CNAME 目标域做一遍 whois/注册商核对，重点找"Creation Date 晚于业务上线"的；
3. 把子域接管纳入 DNS 变更后的定期扫描（本次这类"域名未过期但已易手"最容易被"过期监控"漏掉）。