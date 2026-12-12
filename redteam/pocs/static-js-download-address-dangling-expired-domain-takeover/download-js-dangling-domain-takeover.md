# 静态站点 download.js 悬空外链 → 可抢注接管 APK 分发（供应链投毒面）

## 适用面 / 前置条件

- 交易所、钱包、博彩类产品常见的"PC 下载落地页"：一个纯静态站点（nginx/CDN），
  下载逻辑写在前端 JS 里，形如 `function download(type){ ... window.open(url) }`。
- 特点：**没有服务端 302**，所以任何只盯 `Location` 头或只看首页 HTML 的做法都看不到这条链。
- 零凭据、公网可达即可。本机有系统代理时必须 `curl --noproxy '*'`，否则代理页会造出假 200。

## Step 0：抓 JS，列出全部绝对 URL 与默认分支

```bash
H=<TARGET>                       # 例：oku.okpay01pay.com
curl -sk --noproxy '*' -o download.js \
     -w 'http=%{http_code} size=%{size_download}\n' "https://$H/js/download.js"
sha256sum download.js | cut -c1-16

grep -nE 'var url|default|window\.open|location' download.js
grep -oE 'https?://[0-9A-Za-z._:/-]+' download.js | sort -u
```

实测样本（结构，域名已按实例保留）：

```js
function download(_downloadPath) {
  var url = "http://okzf1112.com//";          // ← 下载地址初值：已注销前官方域
  switch (_downloadPath) {
    case "iOS1":     url = "https://dg99tf.yycdzx.com/zMCs4z";  break;
    ...
    case "Android4": url = "https://www.gof0wsa3s59tumgmeur.live/...azure_authenticator...apk"; break;
    default:         url = "http://00000asdf1.com/";            // ← 未知平台兜底：未注册域
  }
  window.open(url);                                          // ← 纯客户端跳转
}
```

要点：初值分支（`var url = ...`）在所有 case 都没命中前就是"活值"，
`default` 分支无参数调用即可命中。两者都要查。

## Step 1：本地执行站点下发的原始代码，证明兜底分支真实可达

不要靠肉眼读代码判断"能不能触发"，直接把它跑起来：

```bash
node -e '
const fs=require("fs"),vm=require("vm");
const src=fs.readFileSync("download.js","utf8");
const ctx={window:{open:u=>ctx.last=u}};
vm.createContext(ctx); vm.runInContext(src,ctx);
for (const a of ["unknown_platform","",undefined]) { ctx.download(a); console.log(JSON.stringify(a), "->", ctx.last); }
'
```
期望输出（实测）：
```
"unknown_platform" -> http://00000asdf1.com/
""                 -> http://00000asdf1.com/
undefined          -> http://00000asdf1.com/
```

同时确认服务端没有参与跳转：
```bash
curl -skI --noproxy '*' "https://$H/js/download.js" | grep -iE '^(HTTP|location|x-cache-status|content-length)'
```
实测：`HTTP/1.1 200 OK` + `X-Cache-Status: hit` + `Content-Length: 1066`，**无 Location**。

## Step 2：判定域名是否真的脱手（三条独立证据）

```bash
D=okzf1112.com
# (a) 注册局 whois：跑 python socket 打 whois.verisign-grs.com
python3 - <<'PY'
import socket
d="okzf1112.com"                      # 换成候选域
s=socket.create_connection(("whois.verisign-grs.com",43),10)
s.sendall((d+"\r\n").encode()); b=b""
while True:
    x=s.recv(4096)
    if not x: break
    b+=x
print(b.decode(errors="replace"))
PY
# 期望：No match for "OKZF1112.COM"   （= 当前未注册）

# (b) 权威 RDAP：404 = 无记录
curl -s -o /dev/null -w '%{http_code}\n' "https://rdap.verisign.com/com/v1/domain/$D"

# (c) 权威 gTLD 服务器：NXDOMAIN = 无 NS 委派
dig @a.gtld-servers.net "$D" A +noall +comments
dig @a.gtld-servers.net "www.$D" A +noall +comments
curl -s -o /dev/null -w '%{http_code}\n' "http://$D//"     # 期望 Could not resolve host
```

实测：whois 两域均 `No match`（2026-11-19T05:24:41Z）、RDAP 均 404、
`dig @a.gtld-servers.net` 含 www 变体全 NXDOMAIN。三路一致才能下"未注册"结论。

## Step 3：判定它是不是"本品牌的前代官方域"（决定定级，别跳过）

只证明域名未注册，最多是个"无关占位域"；要证明是**本品牌自己的历史官方域**，
才构成真实的品牌侧供应链投毒面。

```bash
# (a) CT 历史：证明它曾经真实注册并配过证书
curl -s "https://crt.sh/?q=$D&output=json" | python3 -m json.tool | grep -E 'not_before|not_after|issuer_name'

# (b) Wayback：拉历史首页，看是否同品牌同模板
curl -s "http://archive.org/wayback/available?url=$D" 
curl -s "http://web.archive.org/web/2022id_/http://$D/" | head -c 2000
```

实测证据链：
- crt.sh：okzf1112.com GoDaddy 证书 2024-07-17→2025-07-17；00000asdf1.com 2024-05-22→2025-05-22
  → 两域都曾真实注册、现已过期。
- Wayback 20220627233607 的 http://okzf1112.com/：
  `<title>首页</title>` + `onclick="download('iOS1')"` +
  `© copyright 2021 OKPay.bet` + `投诉邮箱：okpaybet@gmail.com` + `Telegram：@okpay777`
  → 就是同品牌同模板的官方下载落地页，与当前站点（copyright 2022 OKPay .bet）互为前后代。

## Step 4：排除服务端分支（避免把缓存/UA 差异当成漏洞）

对 `/js/download.js` 和 `/` 做 UA × Accept-Language × Referer 矩阵重放（≥20 组），
记录每次的 sha256 与响应头：

```bash
for ua in "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131 Safari/537.36" \
          "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) Mobile/15E148" \
          "curl/8.5.0" "python-requests/2.31"; do
  for lang in "zh-CN,zh;q=0.9" "en-US,en;q=0.9" ""; do
    curl -sk --noproxy '*' -H "User-Agent: $ua" -H "Accept-Language: $lang" \
      -H "Referer: https://$H/" "https://$H/js/download.js" | sha256sum | cut -c1-16
  done
done | sort | uniq -c
```
实测：27 组全部同一 sha（download.js = d071ba16119d04e1，首页 = 5fa7dab5fac56440），
且恒无 Location → 确认是静态直出，不存在按客户端头切换的服务端逻辑。

## 判据（三条同时成立才算成立）

1. **生产 JS 存在非官方主机名**：作为 `var url` 初值，或 `default`/未知平台的兜底目标；
2. **该主机名当前脱手**：whois 无记录 + RDAP 404 + 权威 DNS NXDOMAIN（含 www 变体），三路一致；
3. **该主机名有本品牌历史痕迹**：CT 证书历史 + Wayback 同品牌落地页，证明是前代官方域。

## 失败 / 误报的常见原因

| 现象 | 原因 |
|---|---|
| 拿到的 JS 里没有可疑域 | 走 CDN 缓存命中旧/新版本，或只看首页 HTML 没抓它引用的 .js；记录 X-Cache-Status + sha256 对齐版本 |
| 打印出 `undefined` 而不是 URL | window stub 写错（`ctx.download` 未持有 ctx），或该版本用 `location.href` 而不是 `window.open` |
| whois 显示有注册人 | 域名被他人（停放商/抢注者）持有 → 不是"未注册"，改走停放域判定法 |
| 只有 whois No match 但无从判断品牌 | 缺 CT/Wayback 的一步，只能按"无关占位域"降级，不要按供应链投毒上报 |
| 怀疑有服务端 302 | 实测 has Location 头 → 那是另一条路（服务端开放重定向），按 open-redirect 单独取证 |
| curl 回 200 但内容是 HTML 代理页 | 未加 `--noproxy '*'`，有系统代理时必踩 |

## 影响面（如实写，别放大）

- 抢注该域即可让**所有走默认分支/未知平台的用户**被导向攻击者控制的下载页；
  配合 Wayback 复刻同品牌模板，可 1:1 伪造并投递恶意 APK → 终端侧凭据/助记词收割。
- 但默认分支需要"未知类型 / 页面被注入 / 外部 H5 调用 download()"才触发，
  正常 UI 只传 7 个已知参数 → 属**潜在**供应链投毒面，不是"任何人打开首页即中招"。
- 定级 medium 合理；已持有该域时才是 high（届时属实际接管）。