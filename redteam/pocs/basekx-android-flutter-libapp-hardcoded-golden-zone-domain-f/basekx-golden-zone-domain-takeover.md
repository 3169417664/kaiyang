# 移动端硬编码落地域「已脱手」判定（以 basekx / golden.zone 为例）

## 适用场景
白标 / 多品牌交易所做 App 侧资产测绘，或任何「App 内 WebView 打开一个第三方绝对 URL」的
落地页 / 活动页 / 客服页 / 帮助中心实现。目标不是找 XSS，而是判**这个域现在归谁**。

## 前置条件
- 已取得目标官方 Android 安装包（官网/官方 CDN 匿名下发即可，无需登录）。
- 能出网 443/53/43（DNS + HTTPS + RDAP），零凭据。
- 本机若挂系统代理/TUN，HTTP 与 RDAP 一律 `curl --noproxy '*'`，否则 RDAP 可能回空体、
  停放页 307 链被中间层改写。
- 只读边界：不注册/不购买/不续费域名，不改任何 DNS，不发任何邮件或消息。

## Step 0 — 取包、定位制品
Flutter 客户端的 Dart AOT 快照在 `lib/<abi>/libapp.so`；React Native 在
`assets/index.android.bundle`（Hermes 头 `c6 1f bc 03`）；原生在 `classes*.dex`。
```bash
unzip -o app.apk 'lib/*/libapp.so' 'AndroidManifest.xml' 'classes*.dex' -d apk
```

## Step 1 — 静态定位「移动端独有」的绝对 URL
Flutter AOT 的字符串池是明文的，直接 grep 即可，不必反汇编：
```bash
strings -a apk/lib/arm64-v8a/libapp.so | grep -iE 'golden|zone' | sort -u
# 例如跨 abi 全扫
for f in apk/lib/*/libapp.so; do echo "== $f"; strings -a "$f" | grep -i 'golden'; done
```
等价的 python 版本（去重、可移植）：
```bash
python3 - <<'PY'
import re, glob
pat = re.compile(rb'[ -~]{6,}')
for p in glob.glob('apk/lib/*/libapp.so'):
    seen = set()
    for s in pat.findall(open(p, 'rb').read()):
        t = s.decode()
        if 'golden' in t.lower() and t not in seen:
            seen.add(t); print(p, t)
PY
```
判据（缺一不可，否则只是「有个字符串」）：
1. 命中的是**完整 scheme+host 字面量**（本例 `https://golden.zone`，全文恰 1 次）；
2. 同串池紧邻存在打开器/业务符号，证明它在代码路径上：
   本例 `_openGoldenZoneWebUrl` / `_openGoldenZoneDeeplink` / `_openGoldenZoneInAppRoute` /
   `GoldenZoneTargetResolver` / `goldenZoneApiMatchesLocal` /
   `package:flutter_bx/views/pages/home/widget/golden_zone/home_local_shortcut.dart`；
3. `AndroidManifest.xml`（或常量里）含 `flutter_inappwebview` / `WebView`，
   即存在把 URL 交给 WebView 的能力；
4. 语义上是**兜底（fallback）默认值**——服务端下发了就用服务端的，拿不到列表时才落到这个
   硬编码域。这决定了触发条件（见 Step 2 与「常见失败原因」）。

## Step 2 — 线上确认该模块启用（否则整条链是死代码）
```bash
curl -sS --noproxy '*' -D - 'https://www.basekx.com/pro/p/golden_zone/list' \
  -H 'version: 3.1.2' -o /tmp/gz.json
head -c 300 /tmp/gz.json
# 期望: HTTP 200, 约 2.6KB, {"code":0,"data":[ ...9 条宫格项... ],"msg":"success"}
```
`version` 头缺失时该族边缘常回 403 空体；带上 App 版本号即可。列表非空 ⇒ 模块在线、
服务端确实在驱动这个宫格，客户端的兜底逻辑有被走到的一天。

## Step 3 — 域名控制权判据（核心）
```bash
dig +short NS golden.zone
dig +short A  golden.zone
dig +short AAAA golden.zone
```
```
ns1.afternic.com.
ns2.afternic.com.
76.223.54.146
13.248.169.48
```
停放 / 交易市场 NS 对照表（命中任一即「注册方不再是品牌运营方」的强信号）：
| NS / 特征 | 含义 |
|---|---|
| `ns*.afternic.com`、`ns*.above.com` | Afternic（GoDaddy 交易市场）挂牌 |
| `*.sedoparking.com`、`*.parkingcrew.net`、`*.bodis.com`、`*.dan.com` | 停放 / 出售页 |
| A 段 `76.223.x` / `13.248.x`（AWS Global Accelerator 后接停放） | GoDaddy/Afternic 停放常用前置 |
阴性对照：运营方自己的权威 NS（本例主域用 `cortney/jack.ns.cloudflare.com`）。NS 仍是运营方
Cloudflare ⇒ 立即停止，本判断不成立。

## Step 4 — 可接管方式：挂牌出售 vs 过期抢注
```bash
curl -sS --noproxy '*' -D - 'https://golden.zone/' -o /tmp/golden.body
cat /tmp/golden.body
# 200 / text/html / 114B -> <script>window.location.href="/lander"</script>

curl -sS --noproxy '*' -D - 'https://golden.zone/lander' -o /dev/null
# 307 Temporary Redirect
# Location: https://forsale.godaddy.com/forsale/golden.zone?utm_medium=parkedpages
# Set-Cookie: pathway=...; Domain=afternic.com
```
`307 -> forsale.godaddy.com` 即「公开挂牌出售」。注意这一步和「过期」是两条不同的路：
- 过期：域名进入 redemption / pendingDelete，要等周期，且可能被抢注者先拿；
- 挂牌：`status: active`，**无需等过期，出价即得**，对攻击方最省事，也最难用「已过期」当借口。

RDAP 固证（`.zone` 注册局 Identity Digital）：
```bash
curl -sS --noproxy '*' -H 'Accept: application/rdap+json' \
  'https://rdap.identitydigital.services/rdap/domain/golden.zone' \
  | python3 -c 'import sys,json;d=json.load(sys.stdin);
print([ (e["eventAction"],e["eventDate"]) for e in d.get("events",[]) ]);
print(d.get("status"), [n["ldhName"] for n in d.get("nameservers",[])])'
# registration 2016-07-18 / expiration 2027-07-18 / ["active"] / ["ns1.afternic.com","ns2.afternic.com"]
```
（.com/.net 用 `https://rdap.verisign.com/com/v1/domain/<d>`，其余查 IANA bootstrap。）

## Step 5 — 差集：证明是「移动端独有」的引用面
```bash
grep -rIl --binary-files=without-match 'golden\.zone' web_bundles/ api_dumps/ || echo 'ZERO in web'
```
命中 0 次 ⇒ web 端（PC/H5/匿名接口下发）完全不引用，常规 web 扫描与爬虫永远发现不了；
这也意味着影响面只落在 App 用户，且修复动作只在客户端 + 域控两侧，不能靠改 web 配置了事。

## 判据汇总（照此下结论，缺项就不要报）
| 要件 | 本目标实测 | 不满足时 |
|---|---|---|
| App 内字面量 + 打开器符号 + WebView 能力 | https://golden.zone ×1，`_openGoldenZoneWebUrl`，flutter_inappwebview | 只是死常量，不成立 |
| 该模块线上启用 | `/pro/p/golden_zone/list` 200 / 9 条 | 死代码，不成立 |
| 域名 NS/A 已非运营方 | ns1/ns2.afternic.com，76.223.54.146 | NS 仍为运营方 Cloudflare ⇒ 不成立 |
| 第三方可获得控制权 | 307 → forsale.godaddy.com，RDAP active + 挂牌 | 仅「停放但未出售/已锁转移」需降级为提示 |
| 引用面 | web bundle 命中 0 | 有 web 引用则扩大影响面，不只写 App |

## 影响（在授权范围内只做陈述，不实际购买）
购买该域后可让 App 内 Golden Zone 的 WebUrl 落地页加载攻击者 HTML：仿冒 App 登录 / 2FA
页面收集口令与短信验证码、伪造活动公告与客服引导；URL 为真实品牌语义，用户在 App 内点击，
无地址栏可辨。当前该域 307 到 GoDaddy 出售页 —— 若客户端走到该兜底分支，用户看到的就是卖域页，
这本身已构成可信度损伤。

## 常见失败原因（踩过的坑）
1. **grep 不到字面量**：Flutter 包开了字符串混淆 / 分片在多个 `libapp.so`（不同 abi 各一份，
   必须全扫）；RN 的 Hermes 字节码需要先解字节码而非直接 strings 明文。
2. **只有字符串没有路径**：必须同时看到打开器函数名或 `.dart` 源路径，否则可能是埋点、
   白名单、注释残留。
3. **把「兜底」当「主路径」**：硬编码值往往是服务端列表拉取失败时的 fallback，正常网络下
   不触发。报告里要写清触发条件（列表接口失败 / 该条目无服务端 URL）。
4. **NS 判错**：只 dig 了 A 记录或用了被污染的本地 DNS，把停放 IP 当成 CDN。必须
   `dig +short NS` 并直连权威 NS 复核（`dig @ns1.afternic.com golden.zone`）。
5. **RDAP 回空**：走了本机代理/TUN。加 `--noproxy '*'`。
6. **把「已停放」等同「可抢注」**：停放 ≠ 可注册。status 仍 active 的只能「买」，不能「抢」；
   两者对客户的修复建议完全不同。

## 证伪条件
- `golden.zone` 权威 NS 回到运营方（如 `cortney/jack.ns.cloudflare.com`）且不再 307 到
  forsale.godaddy.com；或
- 包内不存在该字面量 / 该字面量不在任何 WebView 打开路径上；或
- 该模块已下线（`/pro/p/golden_zone/list` 非 200 或空列表）。
任一成立，本判断作废。

## 参考产物（只读，原样保留）
- DNS 矩阵：`dns_matrix.txt`（NS/A/AAAA/CNAME 全记录 + 权威 NS 复核）
- 停放页证据：`golden.hdr` / `golden.body`（200，`window.location.href="/lander"`）、
  `lander.hdr`（307 → forsale.godaddy.com）
- 注册状态：`rdap2.json`