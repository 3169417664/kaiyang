# App JSBridge 受信主机白名单（sha256 裸域名）里挂着已掉签、可抢注的域 → 抢注即通过 origin 门禁

## 一、原理

一部分 App 的 WebView JSBridge 用「host 白名单」判断当前页面是否可信：把允许调用原生能力的域名在编译期写进
`libapp.so`（或 dex/资源），运行时对 WebView 当前 URL 的**小写裸主机名**求 sha256，再与内置哈希集合比对 ——
**不比证书、不查域名归属、不联网校验**。

一旦白名单里的某个域已经不再被原公司持有（忘续费 / 掉签后未注册），任何第三方花几十块注册该域、在 apex 托管一个页面，
就拿到了与官方完全相同的受信资格：

```
sha256("hashex.vip")  ∈  trusted_host_hashes   →   origin 门禁通过   →   JSBridge 可调
```

配合「深链 / 通用链接能把内置 WebView 导航到任意外部 http(s) URL」这一既有面（`destination=webview` 分支跳过 host 校验），
整条链闭合：投递给受害者一条深链 → WebView 打开抢注者的域 → 白名单命中 → 页面 JS 调用 JSBridge 暴露的原生能力
（打开任意 URL、读写本地数据、读设备信息等，以该 App 实际暴露的 bridge 为准）。

价值点不在「绕过密码」，而在**资产台账失配**：这类域往往曾承载金融 / 消息后台（历史 CT 里的 SAN 就能看出来），
抢注者还能顺带冒充这些已经消失的后台域名做钓鱼，可信度极高。

## 二、前置与边界

1. 有目标 APK（官方渠道可下载）可做静态白名单还原，或此前已 grep 出 host/哈希列表。
2. **只读验证**：WHOIS / RDAP / DNS / CT 查询 + APK 静态分析。
3. **不要真的去注册域名、不要托管页面、不要投递深链** —— 注册会改变第三方命名空间状态，通常越 RoE。
4. 定级必须同时回答两件事：① 验证时点该域确实可注册；② 现包/现网是否仍引用该域（缺②只能算历史残留）。

## 三、复现步骤

### 1) 从 APK 里抠白名单并反查成员资格

```bash
unzip -o app.apk 'lib/*/libapp.so' -d apk
strings -a apk/lib/arm64-v8a/libapp.so | grep -E '^[0-9a-f]{64}$' | sort -u > hashes.txt
# 反查：口径是小写、无端口、无路径的裸主机名
printf '%s' 'hashex.vip' | sha256sum | cut -d' ' -f1 | grep -F -f - hashes.txt
```

阴性对照（必须做，否则口径可能是错的）：

```bash
printf '%s\n'   'hashex.vip' | sha256sum   # 带换行
printf '%s'     'HASHEX.VIP' | sha256sum   # 大写
printf '%s'     'hashex.vip:443' | sha256sum
```

三者都不命中、只有小写裸主机名命中 ⇒ 确认是 `sha256(lower(bare_host))` 口径。同时 grep 包内是否有明文的
`https://<host>/`、SharedPreferences key、白名单数组结构，用于确认「这个哈希确实属于主机白名单」而不是随机常量。

### 2) 三重独立证据证明「该域当前无人持有、可被任意第三方注册」

```bash
# a) 注册局 WHOIS（.vip = whois.nic.vip:43，Identity Digital）
printf 'hashex.vip\r\n' | nc whois.nic.vip 43        # 期望 "No Data Found"（不是 redemptionPeriod）
# b) RDAP
curl -sS -o /dev/null -w '%{http_code}\n' https://rdap.org/domain/hashex.vip   # 期望 404
# c) DNS：四解析器 × 全记录类型
for ns in 8.8.8.8 1.1.1.1 223.5.5.5 9.9.9.9; do
  echo "== $ns"
  for t in A AAAA CNAME NS MX TXT; do dig +short @$ns hashex.vip $t; done
  dig @$ns hashex.vip A | grep -E 'status:'
done   # 期望全空 + status: NXDOMAIN
```

判据：WHOIS `No Data Found` **+** RDAP 404 **+** 四解析器全 NXDOMAIN = 域不在注册局数据库里，任何第三方可立即注册。
（只有 NXDOMAIN 不够：可能注册了未委派。必须 WHOIS/RDAP 双证。）

对照必须做：拿同族已知在用的域打 RDAP，应 200；否则「404」可能是查询链路本身坏了。

### 3) 用 CT 判断它曾是什么（影响面）

```bash
curl -sS 'https://crt.sh/?q=%25.hashex.vip&output=json' | jq -r '.[].name_value' | sort -u
```

本例 45 张证书，SAN 含 `hashex.vip / www / api / openapi / financial / financial-admin / message-admin / registry / *.hashex.vip`；
首张 2023-08（Amazon RSA 2048 M02），末张 2026-08（GoDaddy，有效期到 2027-02）⇒ 2026-08 仍在活跃签发，之后掉签未续。

### 4) 静态确认门禁语义（决定可达成什么）

在 `libapp.so` 里找 bridge 注册与导航判定：

- 是否只对 host/origin 做 sha256 命中（没有证书固定、没有服务端校验）；
- 是否存在「`destination=webview` 时跳过 host 校验」的分支（本例事实：任意 http(s) URL 可载入内置 WebView）；
- 该白名单到底守的是「能调 JSBridge」还是「能加载页面」，两者影响不同。

## 四、判据表

| 现象 | 含义 |
|---|---|
| `sha256(小写裸主机名)` 命中内置哈希 | 该域在受信集合里 |
| 带换行 / 大写 / 带端口的变体不命中 | 口径确认为小写裸主机名 |
| WHOIS `No Data Found`（非 redemption） | 注册局层无此域 |
| RDAP 404 且同族对照 200 | 确证未注册，不是查询失败 |
| 四解析器 × 全记录类型 NXDOMAIN | 无任何委派 |
| CT 有历史有效证书且含业务子域 | 曾是生产域，影响面与钓鱼可信度高 |
| 现包/现网仍引用该域（grep chunk、libapp.so、配置） | 门禁仍生效 → 条件性可利用 |
| 现包已无引用 | 历史残留，降级 |

## 五、失败时的常见原因

- **只查 DNS 就下「可注册」结论**：NXDOMAIN ≠ 未注册，必须 WHOIS 注册局 + RDAP 双证。
- **不做对照**：rdap.org 或 whois 链路异常时会把任意域都判「不存在」；用 3~6 个同族在用域做 200 对照。
- **sha256 口径错**（大写 / 带端口 / 带尾点 / 带换行 / 带 scheme）：会误判「不在白名单」或误判「在」。
- **只看一个版本**：白名单随版本变化，必须写清包名 + 版本号 + 从哪个文件提取（本例 `com.mgbx.global 1.6.5` libapp.so，11 条）。
- **抢注前就写「已可接管」**：注册才是兑现；报告必须写明本轮未注册、未托管、未投递，属条件性风险。
- **把「曾经有过证书」当「现在还在用」**：必须做现包引用核对。

## 六、影响与边界

- 成立条件：白名单成员 **+** 域可注册 **+** 现包仍有该门禁 **+** 存在把 WebView 导向任意外部 URL 的入口（深链 / 通用链接 / 扫码）。
- 可达成：第三方在受信 origin 下调用 JSBridge，取得该 App 暴露给 Web 的原生能力；并可冒充历史后台域做精准钓鱼。
- 不构成：服务端入侵、凭据直接泄露；抢注窗口期内还有商标 / 争议 / 审核等非技术因素。
- 与同一目标上的「Next.js `/_next/image` 白名单 + CSP `img-src` 放行未注册 S3 桶」（KB 条目
  `nextjs-next-image-whitelist-dangling-s3-bucket-csp-image-poi`）是**两条独立链**：那条是 Web 侧图片信任面，
  本条是 App 侧 JSBridge origin 门禁；两者共用的只是「对可被他人认领的资源授予信任」这一模式。

## 七、本次实测参数（复核用）

- 包名 / 版本：`com.mgbx.global 1.6.5`（libapp.so 反汇编还原 11 条 `trusted_host_hashes`，`sha256("hashex.vip")` 精确命中）
- 目标主站：`https://www.mgbx.com`
- 域状态：`whois.nic.vip:43` → `No Data Found`；`rdap.org/domain/hashex.vip` → 404
  （对照 `mgbx.ai` / `mgbx.vip` / `mg88vip.net` / `mg668vip.net` / `mgdevlab.com` / `asterazuluo.com` → 200）；
  `dig` 四解析器 × A/AAAA/CNAME/NS/MX/TXT → 全 NXDOMAIN，`www.` 同
- CT：45 张证书，末张 2026-08-12 GoDaddy，not_after 2027-02-26
- 时间：2026-11-18 14:19–14:25 UTC；全程只读，未注册域、未托管、未向该域发 HTTP、未投递深链