# Imperva/Incapsula 站点 CNAME 悬空判定（ng.impervadns.net → NXDOMAIN）

## 结论先行

- 现象：目标子域仍保留 `CNAME → <7字符>.ng.impervadns.net`，而该 Imperva 客户站点主机名已从平台删除（NXDOMAIN，SOA 归 `impervadns.net`）。
- 性质：**悬空 DNS 记录 / DNS 卫生问题**，定级 low。
- **不是**可利用的子域接管：Imperva 的站点主机名由平台随机分配，外部无法认领同一个 7 字符串，can-i-take-over-xyz 亦将 Incapsula 标为 not vulnerable。可报告范围仅限记录残留本身。

## 前置条件

- 任意公网 DNS 出口（无需认证、无需目标配合）。
- 本机若跑 fake-ip 型代理（Clash/mihomo 等）或企业透明代理：dig 不受影响，但 **所有 curl 必须 `--noproxy '*'`**，否则 DoH 结论会被本地 DNS 污染（常见表现为返回 198.18.x.x 或全部超时）。
- 建议同时具备 dig 与 curl（DoH）。

## 复现步骤

### 1. 取 CNAME 链

```bash
dig @1.1.1.1 api.pre.serviciosfinanciacion.ibercaja.es CNAME +short
# i47qygp.ng.impervadns.net.
```

命中形态：`<7位小写字母数字>.ng.impervadns.net` → Imperva/Incapsula 的客户站点 CNAME。

### 2. 解析 CNAME 目标（核心判据）

```bash
dig @1.1.1.1 i47qygp.ng.impervadns.net A
```

悬空需三条同时成立：

```
status: NXDOMAIN
ANSWER: 0
AUTHORITY: impervadns.net. 900 IN SOA ns1.impervadns.net. hostmaster.incapsula.com. 3001 86400 7200 3600000 600
```

对子域本身做 A 查询时，ANSWER 段只剩 CNAME，整条答案同样是 NXDOMAIN：

```bash
dig @1.1.1.1 api.pre.serviciosfinanciacion.ibercaja.es A
```

```
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN
;; ANSWER SECTION:
api.pre.serviciosfinanciacion.ibercaja.es. 0 IN CNAME i47qygp.ng.impervadns.net.
;; AUTHORITY SECTION:
impervadns.net. 900 IN SOA ns1.impervadns.net. hostmaster.incapsula.com. ...
```

> 注意：`+norecurse` 时 Cloudflare 可能回 SERVFAIL（EDE: no local cache），**SERVFAIL ≠ 站点已删**，必须用递归查询复核。

### 3. 多源 DoH 交叉确认

```bash
curl -s --noproxy '*' -H 'accept: application/dns-json' \
  'https://cloudflare-dns.com/dns-query?name=i47qygp.ng.impervadns.net&type=A'
```

```json
{"Status":3,"TC":false,"RD":true,"RA":true,"AD":true,"CD":false,
 "Question":[{"name":"i47qygp.ng.impervadns.net","type":1}],
 "Authority":[{"name":"impervadns.net","type":6,"TTL":900,
   "data":"ns1.impervadns.net. hostmaster.incapsula.com. 3001 86400 7200 3600000 600"}]}
```

`Status: 3` = NXDOMAIN。Google / AdGuard DoH 应一致。

同时确认父区本身健康：

```bash
curl -s --noproxy '*' -H 'accept: application/dns-json' \
  'https://cloudflare-dns.com/dns-query?name=serviciosfinanciacion.ibercaja.es&type=A'
# {"Status":0, ... SOA ns-487.awsdns-60.com ...}  → 区正常，只是那条记录指向已删站点
```

### 4. 活体对照（证明平台存活、仅该站点被删）

```bash
for n in www.ibercaja.es banca.ibercaja.es ebe.ibercaja.es; do
  dig @8.8.8.8 "$n" CNAME +short
  dig @8.8.8.8 "$n" A +short
done
```

```
# www.ibercaja.es   → gdvcdyk.impervadns.net.  → 45.60.74.87
# banca.ibercaja.es → p2ojnya.impervadns.net.  → 45.60.74.87
# ebe.ibercaja.es   → yefv3ht.impervadns.net.  → 45.60.74.87
```

多个同组织子域解析到同一 Imperva 边缘 IP，说明 Imperva 平台与目标 DNS 区都正常，唯一异常是 `i47qygp` 这个站点已被删除。

> 反面教训：不要拿「同族某个子域」当活体对照而不复验——本例 `liv/pre.serviciosfinanciacion.ibercaja.es` 在发现当日稍晚也变成 NXDOMAIN（原记录 45.60.74.87 已撤）。对照要现取现用，并写明观测时间。

### 5. 为什么不做接管

- `<7char>.ng.impervadns.net` 由 Imperva 在「添加站点」时随机生成，无自助/公开的认领既有主机名接口；新建站点无法得到同一字符串。
- can-i-take-over-xyz 将 Incapsula 归为 not vulnerable。
- 因此报告口径只能是「悬空 CNAME 记录 / DNS 卫生」，不得声称实现子域接管；也不建议在该主机名上做 ACME 证书申请等动作（无收益、徒增痕迹）。

## 判据速查

| 观测 | 判定 |
|---|---|
| CNAME → `<7char>.ng.impervadns.net`，目标 NXDOMAIN + SOA impervadns.net | 悬空记录（不可认领），low |
| CNAME → `<7char>.ng.impervadns.net`，目标 A 有值（如 45.60.74.87） | 站点存活，正常 |
| 目标回 `0.0.0.0` 或 NOERROR 带 A | 不是悬空，可能是站点保留/回源异常，别报接管 |
| `+norecurse` 回 SERVFAIL | 解析器行为，不是删除证据 |
| 全部子域都 NXDOMAIN 且父区 NXDOMAIN | 是整区/DNS 故障，不是单条悬空 |

## 常见误判原因

1. 本机 fake-ip 代理污染 DoH：未加 `--noproxy '*'`。
2. 只测 apex/www，漏掉 `api./pre./liv./test.` 这类悬空高发子域（必须子域枚举）。
3. CNAME TTL=0 但负缓存 600–900s：刚删站点可能短暂仍可解析，换解析器或等 TTL。
4. 把 NXDOMAIN 直接等同可接管：必须再过一遍 provider 是否允许认领（本条即反例）。
5. 拿易变的同族子域做对照且未标注观测时间。

## 留档（2026-11-09，task#7 / finding_id=556）

```
api.pre.serviciosfinanciacion.ibercaja.es  CNAME  i47qygp.ng.impervadns.net   (TTL 0)
i47qygp.ng.impervadns.net                  A      NXDOMAIN, SOA ng/impervadns.net
Cloudflare DoH                              A      {"Status":3}
活体对照 www/banca/ebe.ibercaja.es          A      45.60.74.87（不同 7 字符站点）
```

报告口径：悬空 CNAME / DNS 卫生，severity low，**未实现、也不认为可实现子域接管**。