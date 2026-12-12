# Cloudflare NS 对悬空委派（自我 referral 型 lame delegation）判定与子域接管条件

> 场景：父区（apex）把某个子区**单独 NS 委派**给一对 `*.ns.cloudflare.com`，而该 Cloudflare zone 已被删除 / 从未实例化，父区委派成了"指向空气"。
> 与 Route53 型悬空委托（被委派权威回 `REFUSED`，见 kb 9012）**指纹不同**，这是本条的核心鉴别点：
> - Route53 型：`status: REFUSED`，EDE(23) 明确说 returned REFUSED。
> - Cloudflare 型：`status: NOERROR`、`ANSWER: 0`、`AUTHORITY` 段仍是**该子区自己的 NS**（自我 referral），无 SOA。**看到 NOERROR 不要以为区还活着**，要看清 ANSWER 为空且 AUTHORITY 是自引用。

## 0. 前置条件
- 任意公网 DNS 出口；零凭据、无需目标配合。
- 本机有系统代理 / fake-ip 时：`dig` 可能被污染，DoH 一律 `curl --noproxy '*'`。
- UDP/53 被过滤导致 dig 超时时，对父区权威改用 `+tcp`，别把超时当结论。
- 只读验证不需要账号；**实际认领是写操作**，需事先确认授权范围。

## 1. 取父区权威
```bash
dig +short NS <zone> @1.1.1.1
# 例：toby.ns.cloudflare.com.  <second>.ns.cloudflare.com.
```

## 2. 向父区权威要子区委派（递归器问不出来）
```bash
dig @<parent-ns> <sub>.<zone> NS +norecurse +noall +comments +authority
```
判据：`status: NOERROR`，`ANSWER: 0`，`AUTHORITY` 段出现该子区的 NS 记录：
```
<sub>.<zone>. 300 IN NS <delegated-ns1>.ns.cloudflare.com.
<sub>.<zone>. 300 IN NS <delegated-ns2>.ns.cloudflare.com.
```
→ 证明父区确有委派，且不是 NXDOMAIN、不是 CNAME。

## 3. 直连每条被委派权威问 SOA（定性核心）
```bash
dig @<delegated-ns1> <sub>.<zone> SOA +norecurse
dig @<delegated-ns2> <sub>.<zone> SOA +norecurse
```
判据：`status: NOERROR`，`ANSWER: 0`，`AUTHORITY: 2`，两条记录仍是 `<sub>.<zone>` 自己的 NS，**没有 SOA**。
→ 被委派权威上没有这个 zone（自我 referral = lame delegation）。
- 若任一权威返回 SOA（带 serial/RNAME）→ 子区还活着，**立即停止**，不是悬空委派。

## 4. 三路公共解析器交叉复核
```bash
dig @1.1.1.1 <sub>.<zone> A
dig @8.8.8.8 <sub>.<zone> A
dig @9.9.9.9 <sub>.<zone> A
curl -sS --noproxy '*' 'https://dns.google/resolve?name=<sub>.<zone>&type=A'
```
判据（三路一致才可信）：
- Cloudflare：`status: SERVFAIL` + `EDE: 22 (No Reachable Authority): (at delegation <sub>.<zone>.)`
- Google（dig）：`EDE: 0 (Other): (... Lame delegation at <sub>.<zone> ...)`
- Google DoH：`"Status":2`
> 只有递归侧 SERVFAIL 不算数，必须补第 3 步拿到被委派权威的原始回显。

## 5. 同区对照（必做，防误判）
```bash
dig @<parent-ns> zzq<时间戳>.<zone> A      # 期望 NXDOMAIN → 无泛解析
dig @<parent-ns> www.<zone> A              # 期望正常 A → 解析链本身没问题
```
旁证（可选）：查同一 NS 对承载的**其他子区**是否健康（SOA serial 正常、证书仍在续签）。
→ 若健康，说明 NS 对本身有效，只是本子区被删、父区委派残留，进一步排除"整个 Cloudflare 账号失效"。

## 6. DNSSEC 前置（决定接管能否生效）
```bash
dig +short DS <sub>.<zone> @1.1.1.1
```
必须为空。若父区仍挂 DS 而新建 zone 拿不出对应 DNSKEY，解析会 bogus，接管无效。

## 7. 接管条件（条件描述，只读任务不执行）
- Cloudflare 允许任意账号为**任意域名**创建 zone，不校验父区授权；
- zone 创建后会被分配一对 NS，**只有当这一对与父区委派记录完全一致时 zone 才激活**；
- 因此第三方可用自有账号反复创建/删除同名 zone（或更换账号/申请改派），直到分配到的 NS 对命中父区委派 → 成为该子区权威；
- 拿到权威后可下发：`A` / `CNAME`（钓鱼落地、劫持认证跳转）、`TXT`（完成 DV 证书域名验证，绕过分域所有权校验）、`MX`（伪造该子域发信）；
- 放大点：父区级 Cookie（`Domain=.<zone>`）会被浏览器发往该子域，流量一旦被引过去即可截获会话；
- **诚实边界**：NS 对按账号分配，命中概率取决于可创建账号数与池大小，不能宣称"必然可认领"。

## 8. 实测样本（2026-11-18，只读，未认领任何 zone）
父区 `dexscreener.com`，权威 `toby.ns.cloudflare.com`：
| 步骤 | 回显 |
|---|---|
| 父区委派 | `ik.dexscreener.com. 300 IN NS amit.ns.cloudflare.com.` / `brianna.ns.cloudflare.com.`（NOERROR，AUTHORITY 2） |
| 被委派权威 SOA | amit 与 brianna 均 NOERROR / ANSWER 0 / AUTHORITY 2（自我 referral，无 SOA） |
| 1.1.1.1 | SERVFAIL + `EDE: 22 (No Reachable Authority)` |
| 8.8.8.8 | SERVFAIL + `Lame delegation at ik.dexscreener.com` |
| 9.9.9.9 / Google DoH | SERVFAIL / Status 2 |
| DS | 空 → 无 DNSSEC 阻断 |
| 对照 | `zzq<随机>.dexscreener.com` NXDOMAIN；`www.dexscreener.com` → 104.18.38.143 / 172.64.149.113 |
| 旁证 | crt.sh：该子域证书 2024-04 签发、2024-07-23 到期后停发；同一 NS 对承载的另一子区 SOA serial 2419428637、证书续至 2027-01（NS 对有效，仅本子区被删） |

【结论边界】已验证「父区委派存在 + 被委派权威自我 referral 无 SOA + 三路 SERVFAIL/EDE22 + 无 DS」= 悬空委派成立、接管前置条件具备。
**未验证**「第三方账号实际认领成功」——那需要写操作，本次未执行。报告按 medium / 前置条件成立来写，不要写成"已接管"。