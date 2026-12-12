# Cloudflare NS 对悬空委派：可利用性闸门与影响面量化

## 0. 与 NS1 型的关键区别（别直接套用 kb 12770 的"任意免费账号认领"）
- **NS1 / 多数 DNS SaaS**：父区委派到 `dns1-4.pXX.nsone.net`，任意账号 `add zone` 同名域即成为权威 → 直接接管。
- **Cloudflare**：父区委派到一对 `X.ns.cloudflare.com`，而 zone 的 NS 对是**建 zone 时由 CF 分配**；只有分配结果与父区委派**完全一致**时 zone 才激活。
  - 因此"加一次同名 zone 就能接管"不成立，除非 NS 对按域名确定性分配（现实中不同 zone 会得到不同 NS 对，需实测排除）。
  - 攻击者可行路径只剩：自建多家账号 + 反复建/删 zone 碰撞 NS 对（概率 ≈ 1/池大小，池为数千对量级）。这是越界滥用，攻防评估中默认不执行，报告写"前置条件成立 + 认领需第三方账号与 NS 对碰撞"。
- **判定捷径**：同一品牌不同子区若位于不同 NS 对（如 apex=toby/zelda、某子区=amit/brianna），说明不是按域名确定性分配，碰撞门槛成立。

## 1. 认领闸门（只有以下全成立才谈"可被接管"）
1. 父区权威确有委派：`dig @<parent-ns> <sub> NS +norecurse` → AUTHORITY 出现该子区 NS。
2. 被委派 NS 无 SOA（自我 referral = zone 未实例化）：`dig @<ns1/ns2> <sub> SOA +norecurse` → ANSWER 0 且 AUTHORITY 仍是自己的 NS。
3. 公共解析三路失败（SERVFAIL / EDE22 / "Lame delegation" / DoH Status 2）。
4. `dig +short DS <sub>` 为空（有 DS 则新 zone 拿不出 DNSKEY，接管无效）。
5. **可执行性**：是否有可用 Cloudflare 账号/API token；NS 对是否可能命中。没有就到此为止，不要自行建号认领。

## 2. 影响面量化四查（决定 medium 还是 high）
```bash
# a) CAA：为空 → 认领后可向任意 CA 申请 DV 证书（TXT/DNS-01 可控）
dig +short CAA <apex> @1.1.1.1
# b) DMARC：注意 relaxed 对齐 —— 认领者设置子域 SPF 后，From:*@<sub> 与组织域对齐即可放行
dig +short TXT _dmarc.<apex> @1.1.1.1
#    p=reject 无 sp 时默认覆盖子域，但 SPF/DKIM relaxed 对齐仍能通过；只有 aspf=s/adkim=s 才需要精确子域
# c) 父域 Cookie 是否值得窃取：查各主机的 Set-Cookie
curl -sSI --noproxy '*' -A 'Mozilla/5.0 ... Chrome/120' https://<apex>/ | grep -i set-cookie
#    仅 HttpOnly 的 __cf_bm 之类 → "偷会话"缺乏支撑；只能做 cookie tossing；若存在非 HttpOnly 会话 Cookie 则危害升高
# d) 该子域是否仍在生产引用链（CT 证书是否续签、页面是否加载）
curl -sS --noproxy '*' 'https://crt.sh/?q=<sub>&output=json' | head
```
- 证书：apex 无 CAA + 子域可写 TXT → DV 证书可签发，钓鱼/仿冒可信度大幅提升。
- 邮件：DMARC relaxed 对齐下，控制 DNS 的子域通常可发出 DMARC 通过的 `From: *@<sub>` 邮件（伪造该子域）。
- Cookie：只有 `HttpOnly` 的 CF bot cookie 时，别写"可劫持主站会话"；应写"可向父域写/覆盖 Cookie（cookie tossing），当前无 Cookie 态认证故影响有限"。

## 3. 报告口径
- 只读验证结论写「悬空委派成立、接管前置条件具备」，**不要写"已接管"**。
- 明确列出闸门未满足项（无 CF 账号 / NS 对碰撞），并给资产方可执行的修复：删除父区 NS 记录、CAA、`sp=reject`+严格对齐、CT 监控。

## 4. 实测样本（2026-11-18，ik.dexscreener.com）
| 项 | 回显 |
|---|---|
| 父区委派 | ik 300 IN NS amit/brianna.ns.cloudflare.com（toby 返回 NOERROR/AUTHORITY 2） |
| 被委派 NS | amit/brianna 均 ANSWER 0、自我 referral、无 SOA |
| 公共解析 | 1.1.1.1 EDE22；8.8.8.8 "Lame delegation"；DoH Status 2 |
| DS | 空 |
| CAA | apex 空 → 任意 CA 可签 |
| DMARC | v=DMARC1; p=reject（无 sp）→ relaxed 对齐可被 SPF 通过 |
| Cookie | 仅 __cf_bm HttpOnly (Domain=dexscreener.com) |
| 同 NS 对对照 | jupiter-terminal-rpc.dexscreener.com SOA serial 2419428637（NS 对有效） |
| 凭据 | 平台无 Cloudflare 账号/token → 未执行认领 |