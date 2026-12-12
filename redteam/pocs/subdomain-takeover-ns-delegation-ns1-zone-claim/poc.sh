# 子域委派型子域接管（subdomain takeover via NS delegation）复现手册

## 适用面
父区（apex 在 Cloudflare / Route53 / 任意权威 DNS）对某个子域**单独下发 NS 记录**，
把 `sub.<apex>` 委派给第三方 DNS 服务商（本例 NS1：`dns1-4.p07.nsone.net`）。
这类 DNS 服务允许任意免费账号直接 "add zone" 认领同名 zone；一旦该 zone 无人持守，
任何人都能认领并把该子域解析到自己的主机 —— 品牌受信任子域被第三方完全控制。

> 与常见 CNAME 悬空型接管的区别：不查 CNAME，查的是**子域级 NS 委派**。
> 只扫 CNAME 的目标会整片漏掉这一类。

## 前置
- 可出网，能向公共 DNS（8.8.8.8 / 1.1.1.1 / 9.9.9.9）与父区/委派目标的权威 NS 发查询
- 零凭据，不需要目标侧任何账号
- `curl` 必须 `--noproxy '*'` 直连（经本地/平台 mitm 代理会被改写或 TLS EOF → 假阴性）

## 五步判定（缺一不可）

### 1) 该子域是 NS 委派，不是 CNAME
```bash
nslookup -type=NS sub.<apex> <parent_authoritative_ns>
# 期望：nameserver = dns1.p07.nsone.net / dns2 / dns3 / dns4（第三方 DNS 商，非父区自己的 NS）
```

### 2) 对照组：排除父区泛解析 / 通配行为
```bash
nslookup -type=NS <apex> 8.8.8.8
nslookup -type=A  zzq8f3k2x9.<apex> <parent_authoritative_ns>
# 期望：apex NS = 云厂商 NS（如 lochlan/sara.ns.cloudflare.com）；随机名 NXDOMAIN
```
这一步不做，就会把 CDN 的 `*.apex` 通配解析误报成接管。

### 3) 委派目标侧 zone 已被实例化（= 可被第三方认领的直接证据）
```bash
nslookup -type=SOA sub.<apex> dns1.p07.nsone.net
```
- 命中：返回 `origin / mail addr / serial`（**有 SOA 就说明 zone 已存在于 NS1 侧**，
  serial 常是 epoch，可用来判断何时被写入）
- 若返回 REFUSED / 无 SOA：zone 尚未被认领 ⇒ 属"悬空委派（dangling NS delegation）"，
  面是开的但还没人占，仍是有效可利用面

### 4) 三路解析一致 → 指向与目标无关的主机
```bash
for r in 1.1.1.1 9.9.9.9 8.8.8.8; do nslookup -type=A sub.<apex> $r; done
```
三路一致才排除单一解析器污染/缓存投毒；再反查 PTR，云主机/共享托管的 PTR 常为 NXDOMAIN。

### 5) HTTP 实证：该子域当前返回非目标方内容
```bash
curl -sS -D - --noproxy '*' https://sub.<apex>/
```
命中特征：`HTTP/2 200` + 托管平台特征头（`server: Surge` / `x-nf-request-id` /
`x-github-request-id` / GitHub Pages 等）+ 页面标题与目标业务无关。

## 判定
`1 + 3 + 4 + 5` 同时成立 ⇒ **子域接管成立（已被实际占用）**。
只有 1、无 SOA/A ⇒ **悬空委派**，可被认领但尚未被占。

## 从日志/页面里还能拿到什么
- 页面正文常带**认领者自证的 account 标识与 proof token** —— 记下来作为"不是目标方内容"的硬证据
- 若主站会话 Cookie 作用域为 `Domain=<apex>`（非 `__Host-` 前缀、非 host-only），
  则该子域可被用于读取/覆盖主域 Cookie（需单独验证，本次未复验）

## 常见失败原因
- 走本地/平台 mitm 代理 → curl 被改写或 TLS EOF，误判"无内容"
- 只问递归解析器、不问父区权威 NS → 看到的是缓存，看不到真实委派
- 把 CDN 泛解析（`*.apex` → CDN 边缘）当成接管，未做随机名对照 → 误报
- 随机名恰好撞上真实子域 → 换更长随机串重做对照
- 拿 NS1 的公共 NS 名当唯一证据：多租户 DNS 商会共用 NS 名，必须用 SOA + A 记录确认 zone 真的被实例化

## 处置边界（重要）
只读验证到"第三方内容已在服务"即止。
**不要自行认领目标 zone、不要上传证明页** —— 那会对真实品牌子域产生实际控制，
属越权操作且会污染目标环境。报告里写清委派链、zone 认领状态、第三方回显与影响面即可。