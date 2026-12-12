# Google Play 第三方仿名包判定（品牌冒名分发 / APK 供应链）

## 0. 结论摘要（本靶标实测）

- 官方 Android 包：`siqnnxxilguol1u.vy3lhfwmj7x.gggtivw1dcyxh3k.vpjb9a5dzhj`，versionName `3.1.2`，versionCode 10，
  签名证书 SHA-256 `7f63935173d4d11a0ac51dc5d286959922f96be44720e48919583149c44caecf`（CN=client-344-839）。
  官方只通过官网 / S3 直链分发，**Play 详情页 404**。
- Play 上同名第三方包：`com.buttera.butterandcreahardware`，标题 `BASEKX`，version `3.1.2`，
  Category FINANCE，Contains ads，50+ Downloads，Updated Nov 13 2026，Mature 17+。
- 开发者页 `id=NamAnh`：名下 5 个互不相关应用，其中 2 个 `io.kodular.condatviet2019.*` 为 Kodular 无代码打包。
- 「About the developer」：个人主体 + 尼日利亚地址 + 临时邮箱域；支持邮箱为 gmail；
  隐私政策为 Google Sites 个人页，模板占位符 `[Date]` 未替换，正文却声明收集 KYC 证件/自拍/银行账户/钱包地址。
- 判定：**品牌名 + 版本号冒用成立；开发者主体与运营方无关联成立**。
- 未证实：仿冒包签名指纹、后端域名、是否有凭证/资金外流（APK 全公开只读镜像均取不到）。

## 1. 前置

- 已取得官方 APK（官网直链 / 官方对象存储），本地 `androguard` 或 `aapt2`。
- 能直连 `play.google.com`；有系统代理时先 `--noproxy '*'` 或用固定出口，保证 `hl`/`gl` 一致。
- 零账号、零登录、不安装运行样本（静态只读）。

## 2. 步骤

### 2.1 取官方锚点（分母）

```bash
pip install androguard
python3 - <<'PY'
from androguard.core.apk import APK
a = APK('official.apk')
print('pkg     :', a.get_package())
print('version :', a.get_androidversion_name(), '/', a.get_androidversion_code())
print('cert sha:', a.get_certificates()[0].sha256.hex())
PY

# 等价：aapt2 dump badging official.apk | head -3
#       apksigner verify --print-certs official.apk
```

### 2.2 官方包是否在商店（决定性反证）

```bash
curl -sS -o official_play.html -w '%{http_code} %{size_download}\n' \
  "https://play.google.com/store/apps/details?id=<OFFICIAL_PKG>&hl=en&gl=US"
# 404 + 1673B 错误页 ⇒ 官方未上架 Play
```

阴性对照：随便挑一个确认在架的真实包跑同一命令，必须 200，否则网络/地区参数有问题。

### 2.3 抓候选仿冒包详情页

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124 Safari/537.36'
curl -sS -A "$UA" -o play_detail.html \
  "https://play.google.com/store/apps/details?id=<CANDIDATE_PKG>&hl=en&gl=US"

# 关键字段（HTML 内直接可 grep，不必跑 JS）
grep -o '<title>[^<]*</title>' play_detail.html
grep -oE 'Download [0-9.,]+[KMB]?\+' play_detail.html | head -1
grep -oE 'Updated on [A-Za-z]+ [0-9]{1,2}, [0-9]{4}' play_detail.html
grep -oE 'Contains ads|In-app purchases|Category [A-Z_]+' play_detail.html | head -5
```

### 2.4 抽开发者主体

同页「About the developer」区块通常包含：

- 开发者法定名（个人或公司）
- 联系邮箱 / 地址
- 「App support」支持邮箱
- 隐私政策外链

逐项与运营方工商主体（如 `XX GLOBAL LTD`）比对。个人姓名 + 免费/临时邮箱域 + 与运营地无关的住址，
即「开发者身份与品牌方无关联」的强证据。

### 2.5 开发者主页：app-farm 判定

```bash
curl -sS -A "$UA" -o dev_page.html \
  "https://play.google.com/store/apps/developer?id=<DEV_PAGE_ID>&hl=en&gl=US"
```

判据：

- 名下应用主题互不相关（交易所 / 闹钟 / 相框 / 壁纸 …）；
- 出现 `io.kodular.*`、`com.<builder>.*` 等无代码打包包名；
- 每个应用详情页的「About the developer」都是同一主体与同一邮箱。

满足两条以上 ⇒ 典型的 app-farm/转售账号，不是品牌官方发布账号。

### 2.6 隐私政策外链

打开开发者提供的隐私政策 URL，看：

- 是否为免费建站模板（Google Sites / Wix / Notion …
- 占位符是否未替换（`Last Updated: [Date]`、`Developer: <Name>`）；
- 声明收集的数据范围（KYC 证件、自拍、银行账户、钱包地址 = 高敏感金融数据）。

模板化 + 未替换占位符 = 仓促套牌，进一步排除官方运营方身份。

### 2.7 尝试取仿冒 APK（可选，用于取签名/后端域）

公开只读镜像逐条试，取不到就如实记录阻塞边界：

| 渠道 | 本靶标结果 |
|---|---|
| APKPure 详情页 | 410 / The page can't be found |
| APKMirror 搜索 | No results |
| Aptoide API | 无结果 |
| apkcombo.com | 域名已过期 |
| apkmonk / apk.support | DNS 不解析 |
| apkfab | 403 (Cloudflare) |
| Wayback Machine | 无抓取 |
| 浏览器 MCP | root 沙箱无法启动 |

## 3. 判据（三条齐全才定性）

1. 品牌名一致 **且** 版本号/描述与官方线上完全一致；
2. 开发者主体与品牌运营方法人无任何关联（个人 + 临时邮箱 + 跨主题 app-farm）；
3. 官方包在商店 404，商店内同品牌只有该第三方包。

## 4. 边界与证伪

- **不可越界**：APK 未取到时，只能写「品牌冒名分发成立」，不得写「凭证外流 / 资金被盗」。
  签名指纹、后端域名、是否回传用户输入均属**未知项**，报告必须显式标注未知。
- **证伪条件**：运营方对该开发者账号的书面授权；或仿冒包后端即官方 API 且签名与官方发布链一致
  ⇒ 则「冒名」不成立。
- 只读原则：不注册/不登录 Play、不安装运行 APK、不向任何后端提交数据。