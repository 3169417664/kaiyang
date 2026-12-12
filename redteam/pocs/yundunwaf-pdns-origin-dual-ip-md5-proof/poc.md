# 阿里云盾(yundunwaf)前置站点：被动DNS 定位源站 + :80 直连复现同构响应

> 适用前提：目标域名当前 DNS **只有 CNAME 到 *yundunwaf*.com、没有 A 记录**，
> 且同组织内找不到直连子域（否则先按 kb#551 用子域直解析，更省事）。

## 前置条件

| 项 | 要求 |
|---|---|
| 出口 | **国内出口**。源站段 121.207.x / 211.155.x 对境外出口常 L4 超时；本次用国内 HTTP 代理 `122.246.4.30:17981` |
| 凭据 | 无。全程匿名只读 GET |
| 工具 | curl、md5sum、dig；被动DNS 用 mnemonic pdns API |
| 纪律 | 每步用 `-w '%{remote_ip}'` 核对真实对端；**本地 HTTP 代理会按 Host 分流造假象（kb#28）**，必要时 `--noproxy '*'` 或换纯直连出口 |

## ① 确认前置是云盾 WAF（当前解析拿不到源站）

```bash
dig +short vipshop.99.com CNAME     # → *.yundunwaf4.com / yundunwaf5 / yundunwaf2
dig +short vipshop.99.com A         # → 101.37.44.x / 101.37.43.x（阿里云杭州边缘）
```
两条同时看：CNAME 指向 yundunwaf、A 全是 101.37.x 边缘 ⇒ 当前路径下无源站线索。

## ② 被动DNS 历史取候选源站 IP（本手法的关键一步）

mnemonic passive DNS（本次可用）：

```bash
curl -sS "https://api.mnemonic.no/pdns/v3/vipshop.99.com?limit=50" \
 | python3 -c 'import sys,json;d=json.load(sys.stdin);[print(r.get("rrtype"),r.get("answer"),r.get("firstSeen"),r.get("lastSeen"),r.get("times")) for r in d.get("data",[])]'
```

本次结果：
- `vipshop.99.com → 121.207.243.47`（2018-02 ~ 2024-01，542 次）
- `vipshop.99.com → 211.155.106.137`（2024-03）
- `168shop.99.com → 121.207.243.47`（238 次）

> 备选源：crt.sh / rapiddns sameip 反查 / 其他历史 DNS 库（可用性矩阵见 kb#68）。
> 判定候选的标准：多条 A 记录、时间跨度长、多次出现；单次出现且落在 CDN 段的一律先当噪声。

## ③ 经 WAF 取基线（md5 对照）

```bash
curl -sS --max-time 25 -D edge.hdr -o edge.html -w 'edge: %{http_code} %{size_download} remote=%{remote_ip}\n' \
  https://vipshop.99.com/
md5sum edge.html; grep -iE '^(HTTP/|server:|location:)' edge.hdr
```
本次：`HTTP 302 / 142B / md5 82c98e8e012b79c922655461171ccontrol channelfa / Server: openresty / Location: https://nshop.99.com/`

## ④ 直连源站 :80（Host=生产域名）+ md5 比对

```bash
curl -sS -x http://122.246.4.30:17981 -D ori.hdr -o ori.html \
  -w 'origin: %{http_code} %{size_download} remote=%{remote_ip}\n' \
  -H 'Host: vipshop.99.com' http://121.207.243.47/
md5sum ori.html; grep -iE '^(HTTP/|server:|location:|x-nd-cache:)' ori.hdr
```
本次：`HTTP 302 / 142B / md5 82c98e8e...（与 edge 完全一致）/ Server: nginx/1.20.0 / Location 相同 / X-ND-Cache: 176`

**判据**：正文 md5 逐字节相同；`Server` 头可以不同（边缘 openresty vs 源站 nginx/1.20.0，反证 WAF 已被绕开）；
响应里**没有** `acw_tc` / `yundun` 一类 WAF cookie（有的话你还在 WAF 后面，别下结论）。

## ⑤ Host 矩阵 + 第二源站复现（排除"泛 vhost 通吃"错觉）

```bash
for h in shop.99.com vipshop.99.com 168shop.99.com nshop.99.com randomnonexist.example; do
  curl -sS -x http://122.246.4.30:17981 -o /tmp/b -D /tmp/h \
    -H "Host: $h" http://121.207.243.47/ -w "$h %{http_code} %{size_download} " ; md5sum /tmp/b
done
```
本次：
- `shop.99.com / vipshop.99.com / 168shop.99.com` → 302 / 142B / **同一 md5** ⇒ 同一集群共用源站
- `nshop.99.com` → 301 / 162B / md5 `4f8e702ccontrol channel44ec5d4de32740c0ecbd97` → `https://nshop.99.com<path>`
- 随机 Host → 不应返回同构响应；若也返回同样 302，说明是泛 vhost，需改用其他判据确认归属

再用第二个历史 IP 复跑一次 `211.155.106.137:80` + `Host: vipshop.99.com`，确认为双活/主备而非单点巧合。

## ⑥ 定级边界（只读，勿写）

```bash
curl -sS -x http://122.246.4.30:17981 --connect-timeout 8 -o /dev/null \
  -w 'origin:443 -> %{http_code}\n' -H 'Host: vipshop.99.com' https://121.207.243.47/
```
本次：两源站 `:443` 直连与代理 CONNECT 均超时；`:80` 任意路径仅 301 升级 HTTPS，
未回吐支付/业务数据 ⇒ 只暴露"源站归属 + 骨架响应"，影响为信息级，定 **low**。
若源站 443/80 能吐业务页、后台、支付接口，则此手法可直接升级为 WAF 绕过入口，另立条目。

## 失败时的常见原因

1. **境外出口超时**：121.207.x / 211.155.x 对境外 L4 丢包，换国内出口再试。
2. **本地代理按 Host 分流**：明明源站不通却返回 200/302 → 看 `%{remote_ip}`，加 `--noproxy '*'` 复核。
3. **源站已下线/换 IP**：被动DNS 里最老的一批 IP 常常已停用；取 `lastSeen` 最新的那条优先。
4. **仍在 WAF 后**：响应带 `acw_tc`、`Set-Cookie: ...yundun...` 或 Server 为 openresty 且正文与边缘不同 → 你打到的是边缘不是源站。
5. **泛 vhost 误判**：随机 Host 也返回同构响应时，md5 一致不能证明归属，需有"随机 Host 不同响应"的阴性对照。
