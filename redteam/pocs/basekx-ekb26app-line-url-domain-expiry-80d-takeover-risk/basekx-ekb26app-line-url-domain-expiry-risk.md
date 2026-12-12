# 移动端线路主机域「临近到期」接管风险判定（basekx / ekb26app.cfd、ekb26app.cyou）

## 适用场景
白标 / 多品牌交易所，或任何「App 通过远端配置（OSS/S3 对象、接口）下发线路主机域名」的架构。
要回答的不是「有没有漏洞」，而是：**这些仍在服务的主机域，注册权还能不能保住？**
判据不成立（域已非运营方）时不要用本条，改走「已脱手 / 已停放挂牌」判据（同类条目 #23437 golden.zone）。

## 前置条件
- 零凭据：只需公网 53/443 只读访问。
- 已知客户端线路配置来源（本例 `libapp.so` 里 strings 命中的 OSS 对象 URL）。
- 本机有系统代理 / TUN / fake-IP 时，curl 一律加 `--noproxy '*'`，否则 RDAP 可能回空体、302 链被中间层改写。
- 只读边界：不注册、不续费、不改 DNS、不发信、不写任何对象。

## Step 1 — 匿名取线路配置（确认真实下发面）
```bash
curl -sS --noproxy '*' -H 'User-Agent: <Mobile UA>' \
  'https://ek26-files.oss-accelerate.aliyuncs.com/line/line-url'
# 期望 200 / 741B：
# {"code":0,"data":[
#   {"lineUrl":"https://line-c.ekb26app.cfd","otcUrl":"https://line-c.ekb26app.cfd/otc"},
#   {"lineUrl":"https://line-c.ekb26app.cyou","otcUrl":"https://line-c.ekb26app.cyou/otc"}]}
```
静态侧证该端点确在生产代码路径上（不是注释/埋点）：
```bash
strings -a apk/lib/arm64-v8a/libapp.so \
  | grep -c 'ek26-files.oss-accelerate.aliyuncs.com/line/line-url'   # 期望 1
```

## Step 2 — 归属判定：是不是运营方自己的域
```bash
dig +short NS ekb26app.cfd @1.1.1.1
dig +short NS ekb26app.cyou @1.1.1.1
dig +short NS basekx.com   @1.1.1.1
# 本例三者的 NS 均为：
#   hans.ns.cloudflare.com.
#   isabel.ns.cloudflare.com.
```
判读：
- 与品牌主域 **同一对 Cloudflare NS** ⇒ 同一 Cloudflare 账号托管 ⇒ 运营方自持，风险成立。
- NS 为 `ns*.afternic.com` / `sedoparking` / `parkingcrew` / `bodis` / `dan.com` ⇒ 已脱手，换用「已停放/已挂牌」判据。
- 只看到 A 记录指向 Cloudflare 段不足以证明归属（大量第三方域也在 CF 后）。

## Step 3 — 到期日：注册局权威 RDAP（关键判据）
```bash
curl -sSL --noproxy '*' -H 'Accept: application/rdap+json' \
  'https://rdap.org/domain/ekb26app.cfd'
# 302 → https://rdap.centralnic.com/cfd/domain/ekb26app.cfd
# events:
#   registration 2026-02-06T03:24:12Z
#   expiration   2027-02-06T23:59:59Z
# registrar: Gname.com Pte. Ltd.   status: clientTransferProhibited
```
`ekb26app.cyou`：2026-02-06 注册、2027-02-06 到期（同日同时刻，同一批注册）。
**距 2026-11-18 仅 80 天（阈值 90 天）。**

要点：
- 必须跟 302（`-L`）到注册局 RDAP；只读 whois 摘要可能拿到缓存/过期值。
- `expiration` 是唯一硬判据；`status` 只用来判转移锁强度（缺 `clientTransferProhibited` 时风险再加一档）。

## Step 4 — 证明仍在服务（不是历史残留）
```bash
echo | openssl s_client -connect line-c.ekb26app.cfd:443 \
  -servername line-c.ekb26app.cfd 2>/dev/null \
  | openssl x509 -noout -subject -dates
# subject=CN=ekb26app.cfd  SAN=*.ekb26app.cfd
# notAfter=Jan 18 08:58:42 2027 GMT   （2026-10-20 刚续期 ⇒ 仍在运维）

curl -sS --noproxy '*' 'https://line-c.ekb26app.cfd/pro/p/app/conf' -H 'version: 3.1.2' | sha256sum
curl -sS --noproxy '*' 'https://www.basekx.com/pro/p/app/conf'    -H 'version: 3.1.2' | sha256sum
# 两侧同为 5ede427630cdce261a6efb90da9a0069b9198f0b7fa530a8be18698306233964（200 / 3925B）
```
字节级一致 ⇒ 线路主机承载的就是主站同一后端，不是空挂的旧域名。

## Step 5 — 阴性对照（防止阈值判读失真）
| 域 | 注册 | 到期 | 距 2026-11-18 |
|---|---|---|---|
| ekb26app.cfd / .cyou | 2026-02-06 | 2027-02-06 | **80 天（命中）** |
| ekb27app.cfd / .cyou | 2026-11-05 | 2027-11-05 | 352 天（阴性） |

同族新一代线路域刚注册一年多到期，说明「80 天」是上一代线路域的漏续窗口，而非全族统一策略。

## 判据汇总（缺项不要报）
| 要件 | 成立条件 | 本例 |
|---|---|---|
| 线上仍在用 | 线路配置 200 且包含该 host，静态侧证端点在生产路径 | ✅ 741B / libapp.so ×1 |
| 归属运营方 | NS 与品牌主域同一 Cloudflare 账号对 | ✅ hans/isabel |
| 到期临近 | RDAP expiration − today < 90 天 | ✅ 80 天 |
| 仍在服务 | 证书有效 + 后端指纹与主站一致 | ✅ notAfter 2027-01-18 / 同 sha256 |
| 未失控 | 未进入 redemption/pendingDelete，NS 仍在运营方 | ✅ status 正常 |

## 影响路径（陈述，不实际抢注）
域名失效时间线：到期 → 宽限期（约 0–30 天，仍可续）→ redemptionPeriod（约 30 天，高价赎回）→ pendingDelete（5 天）→ 释放。
释放后第三方注册，**客户端无需任何改动**：App 仍按原 `line-url` 下发的主机连接，
攻击者可用 Let's Encrypt 为同名域签发有效证书，从而：
- 伪造登录 / 2FA 页面收割口令与短信码；
- 劫持 OTC 下单与收款地址；
- 篡改行情/公告，做交易误导。

## 常见失败原因
1. **RDAP 空体 / 结果不一致**：走了本机 TUN 或系统代理。加 `--noproxy '*'`，并确认 302 已跟随。
2. **拿 whois 摘要当到期日**：缓存滞后，必须用注册局 RDAP endpoint（.cfd/.cyou → rdap.centralnic.com）。
3. **只 dig A 就判归属**：Cloudflare 前置的第三方域同样解析到 CF 段，必须比 NS 对。
4. **只看到期不验在服**：已停摆的旧域即使到期也没有接管价值，必须用证书 + 后端 sha256 证明仍在承载。
5. **忘做家族对照**：容易把「所有线路域都剩几个月」误报为单点漏续风险；先找同族新域做阴性对照。
6. **把风险当已可利用**：未到期、NS 未脱手时只能报 low 风险项，写清「当前不可利用、漏续后才成立」。

## 修复建议（给客户）
- 开启注册商自动续费 + 注册商账户 2FA；确认 `clientTransferProhibited` / `clientDeleteProhibited` 均在。
- 线路域统一纳入资产到期台账（阈值 90/60/30 天告警），并与品牌主域同账号集中管理。
- 客户端侧对线路主机做证书 pinning / 域名白名单校验，降低域名被接手后的收益。

## 证伪条件
- RDAP `expiration` 距今天 > 90 天；或
- 该域已从 live line-url 响应中移除；或
- `line-c.ekb26app.cfd` 不再返回与主站一致的 `/pro/p/app/conf`（无在服后端）；或
- NS 已离开运营方 Cloudflare 账号（此时改为「已脱手」判据，而不是到期风险）。

## 与同类条目的区别
- #23437（golden.zone）：域 **已** 转 Afternic 挂牌，第三方出价即得 —— 已脱手、可立即接管。
- 本条（ekb26app.*）：域 **仍** 在运营方手里并正常服务，仅剩 80 天到期 —— 未失控，属运维/供应链风险（low）。