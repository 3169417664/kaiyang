# 白标品牌域 EPP 锁缺失判定（RDAP status 取证）

## 0. 结论形态（先明确这条能证明什么、不能证明什么）

**能证明**：该域在注册局侧没有任何 `clientTransferProhibited` / `clientDeleteProhibited` 保护，
转移与删除的唯一防线就是注册商账户本身；同主体主域有锁，说明这是配置差异而非 RDAP 不显示状态。

**不能证明**：域名当前可被第三方接管。兑现路径必须是「注册商账户先失陷」（凭据复用、钓鱼、
客服社工、注册邮箱域被攻陷），因此按 low 出，不要写成 domain takeover。

## 1. 前置

- 零凭据，仅需公网 443 直连。
- 本机若挂系统代理，**必须** `--noproxy '*'`：代理/中间层会改写或清空 RDAP 响应，导致把
  "有锁" 误判成 "无锁"（或反之），这是本检查最常见的假阴性来源。
- 用注册局权威 RDAP，不要只看注册商 whois 文本的 `Domain Status:` 行（会被裁剪/格式化）。

## 2. 取数

### 2.1 Verisign 注册局（.com / .net 权威）

```bash
for d in mg250.net mgbx.com; do
  tld=${d##*.}
  echo "=== $d"
  curl -s --noproxy '*' -m 20 -H 'Accept: application/rdap+json' \
    "https://rdap.verisign.com/$tld/v1/domain/$d" \
  | python3 -c '
import json,sys
j=json.load(sys.stdin)
print("status      :", j.get("status"))
ev={e["eventAction"]:e["eventDate"] for e in j.get("events",[])}
print("registration:", ev.get("registration"), "expiration:", ev.get("expiration"))
print("ns          :", [n["ldhName"] for n in j.get("nameservers",[])])
print("secureDNS   :", j.get("secureDNS"))
for ent in j.get("entities",[]):
    if "registrar" in ent.get("roles",[]):
        for f in ent.get("vcardArray",[[],[]])[1]:
            if f[0]=="fn": print("registrar   :", f[3])
'
done
```

### 2.2 其它 TLD

```bash
# rdap.org 会 302 到权威 endpoint；404 时改用 IANA bootstrap 查该 TLD 的 rdap 基址
curl -sL --noproxy '*' -H 'Accept: application/rdap+json' https://rdap.org/domain/<域>
curl -s --noproxy '*' https://data.iana.org/rdap/dns.json | \
  python3 -c 'import json,sys;d=json.load(sys.stdin);print([s for s,t in d["services"] if "<tld>" in s for s in t])'
# 已知：.io → https://rdap.identitydigital.services/rdap/domain/<域>（不属 Verisign，别拼 rdap.verisign.com/io/...）
```

### 2.3 业务面与邮件面补强

```bash
NS=ns-681.awsdns-21.net          # 用该域自己的权威 NS，避免递归负缓存
dig +short www.<域> CNAME @$NS   # 白标前端入口（例：ha11.shieldedges.com）
dig +short TXT <域> @$NS         # 0 条 = 无 SPF
dig +short MX  <域> @$NS         # 0 条 = 无收信
dig +short TXT _dmarc.<域> @$NS  # 空 + NXDOMAIN = 无 DMARC，可被冒名发信
```

## 3. 判据（三条全中才判成立）

1. 目标域 `status` 仅 `["active"]`（或只有 renew/update 类），**不含**
   `clientTransferProhibited`、`clientDeleteProhibited`。
2. 同主体对照域 `status` 含 `client transfer prohibited` —— 用来排除
   「RDAP 本来就不输出 EPP 状态」这一解释。对照域优先级：主品牌 .com > 同注册商同账户兄弟域。
3. 该域是真实业务面域名（白标前端 CNAME 目标 / 发件域 / App 内链接域），不是闲置域。
4. 附加读数：`registration` 距今 < 1 年 ⇒ 新增白标域，品牌沉淀浅、被劫持后追溯与申诉成本更高。

## 4. 实测样例（task#17，2026-11-18）

| 域 | RDAP status | registration | registrar | 备注 |
|---|---|---|---|---|
| mg250.net | `["active"]` | 2026-01-12 | Amazon Registrar, Inc. | 白标前端 `www` → `ha11.shieldedges.com`；TXT/MX 空、`_dmarc` NXDOMAIN |
| mgbx.com（对照） | `["client transfer prohibited"]` | 2004-10-31 | Dynadot Inc | 主品牌域，有转移锁 |
| mgbx.io（对照） | 本次未取到（rdap.org 404） | - | - | 需走 Identity Digital RDAP 再核 |

结论口径：「白标品牌域 mg250.net 在注册局侧无任何转移/删除锁，域控安全全部押在注册商账户；
同主 .com 域有锁，差异真实。兑现需注册商账户失陷 ⇒ low。」

## 5. 假阴性排查

- 返回 400/空体 → 走了代理，加 `--noproxy '*'` 直连注册局 RDAP 域名。
- `.io`/`.dev` 等 `rdap.verisign.com` 400 → 换 IANA bootstrap 的权威基址。
- 只看 whois 文本 → 换 RDAP 的 `status` 数组为准。
- 混淆锁的层级：`clientXXX` 是注册商侧锁（账户内可解除），`serverXXX` 是注册局侧锁；
  报告里必须区分，两者风险强度不同。

## 6. 升级条件（逐条验证后才允许提级）

- 注册商账户入口存在弱口令 / 无 MFA / 密码重置链可绕；
- 注册邮箱域与自有邮件域同域，且该邮件域 SPF/DMARC 缺失（可冒名发信 → 重置注册商账户）；
- 域名已过期进入 grace / redemption 期（此时抢注路径真实存在）。

任一成立才从 low 往上提；否则保持 posture 级。