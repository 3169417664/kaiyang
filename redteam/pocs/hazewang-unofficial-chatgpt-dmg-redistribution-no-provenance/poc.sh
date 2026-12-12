# 非官方站点匿名再分发 OpenAI 签名 ChatGPT.dmg：无 sha256、无签名说明、无来源链

## 0. 一句话

目标站点在自家下载页上直接托管并匿名分发一份 **75 MiB 的 `ChatGPT.dmg`**。包内签名链确实指向 OpenAI（`Developer ID Application: OpenAI OpCo, LLC (2DC432GLL2)`），但站点侧**没有提供 sha256/md5、没有签名指纹、没有官方下载地址出处**，也没说明转载关系。任何上游篡改都无法被下载方发现——这是供应链可验证性缺失，不是「站点投毒已成立」。

## 1. 前置条件

- 能访问目标下载页与文件 URL（零账号、零 Cookie）。
- 本地有 `7z`（或 `dmg2img` + `hfsplus`）、`openssl`、`codesign`（macOS）或纯离线 7z 解包。
- 磁盘 ≥ 300 MiB（解包后体积翻倍）。
- 必须直连（`curl --noproxy '*'`）：走平台 mitm 代理会改变字节数/断连，直接污染 sha256 判据。

## 2. 步骤

### S0 取文件并算指纹

```bash
curl -sk --noproxy '*' -o ChatGPT.dmg "https://<站点>/<路径>/ChatGPT.dmg" -w '%{http_code} %{size_download}\n'
ls -l ChatGPT.dmg
sha256sum ChatGPT.dmg; md5sum ChatGPT.dmg
# 本例：约 75 MiB；sha256=49b33cad…（入库只记前缀，逐次现算）
```

判据：`200` 且 `size_download` 与 `Content-Length` 一致；同一 URL 两次下载 sha256 必须相同（排除动态打包）。

### S1 页面侧“可验证性”检查（本条的核心判据）

```bash
curl -sk --noproxy '*' "https://<站点>/<下载页>" -o page.html
grep -oiE 'sha256|sha-256|md5|checksum|签名|signature|fingerprint|公证|notariz|apple\.com|openai\.com' page.html | sort | uniq -c
```

判据：

- **命中即证否本条**：页面给出可核对的 sha256 且与 S0 一致，或直接指向 `openai.com` 官方下载地址。
- **本条成立形态**：以上关键词 **0 命中**，页面只有「下载 / 版本号 / 大小 / 更新日期」这类描述。

### S2 解开 DMG，确认包内签名归属（证明“确实是 OpenAI 的包”，而不是自签）

```bash
7z x -y ChatGPT.dmg -o./dmg_out >/dev/null
ls dmg_out                       # 通常是 <App>.app/ 或 .hfs
APP=$(find dmg_out -maxdepth 3 -name '*.app' -print -quit)
codesign -dv --verbose=4 "$APP" 2>&1 | grep -E 'Identifier|TeamIdentifier|Authority|Timestamp'
codesign --verify --deep --strict --verbose=2 "$APP"
```

命中形态（本例）：

```
Identifier=com.openai.chat
TeamIdentifier=2DC432GLL2
Authority=Developer ID Application: OpenAI OpCo, LLC (2DC432GLL2)
Authority=Developer ID Certification Authority
Authority=Apple Root CA
```

判据：`Authority` 链能走到 `Apple Root CA`，且 `TeamIdentifier=2DC432GLL2`（OpenAI 的 Team ID）。这说明**包本身是官方签名的**，风险不在“伪造包”，而在“分发渠道不提供可验证性 + 无法证明这份字节未被二次封装”。

### S3 检查是否被二次封装/夹带（定向否定项）

```bash
# 包内是否夹带站点自有资源/配置
grep -rlE 'hazewang|hz_api_|hz_partner_|hz_recharge_|sk-[A-Za-z0-9]{20,}' dmg_out 2>/dev/null | head
# 是否有额外 pkg / 安装脚本 / launchd 项
find dmg_out -maxdepth 4 \( -name '*.pkg' -o -name '*.sh' -o -name '*.plist' \) -print | head
# 嵌入描述文件里的 Team ID 是否同样为 OpenAI
plutil -p "$APP/Contents/embedded.provisionprofile" 2>/dev/null | grep -i teamidentifier
```

本例结果：站点关键字与 `sk-` 全部 **0 命中**，无额外 `pkg`/安装脚本，`embedded.provisionprofile` 的 `TeamIdentifier` 也是 `2DC432GLL2`。⇒ **未发现夹带**，但不能据此说「转载无害」（见边界）。

## 3. 判据汇总

| 观测 | 结论 |
|---|---|
| 文件可匿名下载，`200` + 完整字节 | 分发行为成立 |
| 页面无 sha256/md5/签名/官方出处 | **可验证性缺失成立**（本条定性依据） |
| `codesign` 链到 `OpenAI OpCo, LLC (2DC432GLL2)` → Apple Root CA | 包体是官方签名的 |
| 包内站点关键字/`sk-`/额外 pkg 脚本 0 命中 | 本轮未发现夹带（不等于永久安全） |
| 站点自述「官方下载」「正版」但无出处 | 属误导性表述，可并入报告 |

## 4. 影响与边界（照抄，别夸大）

- **成立**：匿名再分发 + 零校验值 + 零来源声明 ⇒ 下载方无法验证拿到的是否为官方字节；一旦上游被替换/中间人替换，无人能发现。
- **不成立**：本轮**没有**发现恶意代码、没有发现签名伪造、没有发现夹带站点自有逻辑。`codesign` 证明包体是 OpenAI 官方签名。
- 因此定级 low（供应链风险/合规），不是「投毒事件」。写报告时务必区分「可验证性缺失」与「已被篡改」。
- 版本会更新：sha256 与体积都要现算，不要把本条的数值当固定指纹。

## 5. 失败时的常见原因

| 现象 | 原因 / 处置 |
|---|---|
| 下载 200 但 sha256 每次不同 | 站点做了动态打包/注入；这本身就是更强的信号，单独记录 |
| `7z x` 报不是 DMG | 实际是 zip/pkg 或 HTML 错误页；先 `file ChatGPT.dmg` |
| `codesign` 不可用（Linux） | 用 `7z` 解包后离线读 `CodeResources` / `embedded.provisionprofile`，或改在 macOS 上跑 |
| `Authority` 只到自签 | 立刻升级结论：签名不是 OpenAI 的，属伪造包 |
| 页面有 sha256 但与本文件不符 | 属「提供了校验但值错误」，比不提供更值得报 |
| 走代理后体积/sha256 异常 | 必须 `--noproxy '*'` 重新下载再算 |

## 6. 处置建议

- 分发页应给出 sha256 + 官方 `openai.com` 下载链接，并说明转载关系与更新同步机制。
- 用户侧只从官方域名下载；第三方镜像必须先比对官方 sha256 与 `codesign` Team ID。