# APK 内 ShareSDK.xml 第三方 OAuth 应用密钥硬编码 —— 提取与判定

## 适用面 / 前置条件
- 目标有官方 Android 客户端，且接了 Mobtech ShareSDK（国内 App 极常见，社交登录/分享）。
- 只需能下载 APK + 本机 `unzip` / `python3`，**不需要账号、不需要向目标或第三方发任何请求**。
- 本文实测对象：交易所类 App（包名形如 com.xxx.yyy），生产签名包，非 debug。

## 一、定位配置
```bash
unzip -l app.apk | grep -iE 'ShareSDK|sharesdk'      # 典型：assets/ShareSDK.xml
# 其它可能位置：res/raw/sharesdk.xml、assets/sharesdk/*.xml
unzip -p app.apk assets/ShareSDK.xml
```

实测拿到的**真实格式**（值是属性，不是子元素；注意别照抄成 `<FacebookAppSecret>`）：
```xml
<?xml version="1.0" encoding="utf-8"?>
<DevInfor>
<Facebook Id="8" SortId="8" ShareByAppClient="true" Enable="true"
          ConsumerKey="<REDACTED>" ConsumerSecret="<REDACTED>" RedirectUrl="https://<目标域>" />
<Twitter  Id="9" SortId="9" ShareByAppClient="true" Enable="true"
          ConsumerKey="<REDACTED>" ConsumerSecret="<REDACTED>" CallbackUrl="https://<目标域>" />
<Telegram Id="47" SortId="47" RedirectUrl="null" />
<Line     Id="42" SortId="42" Enable="true" Callbackscheme="lineauth"
          ChannelID="<REDACTED>" ChannelSecret="<REDACTED>" RedirectUri="https://<目标域>" />
</DevInfor>
```
- Facebook：`ConsumerKey` = AppId，`ConsumerSecret` = AppSecret。
- Twitter：`ConsumerKey` / `ConsumerSecret` = API key / API secret。
- LINE：`ChannelID` / `ChannelSecret`，`Callbackscheme` 一般为 `lineauth`。
- Telegram 条目通常只有 RedirectUrl（无 secret），不算泄露。

## 二、批量扫描脚本（多 APK 一起跑）
```python
#!/usr/bin/env python3
# scan_oauth_cfg.py —— 离线扫 APK 内 ShareSDK/第三方 OAuth 配置，输出命中行（值打码）
import re, sys, zipfile, os
PAT = re.compile(rb'(ConsumerKey|ConsumerSecret|AppSecret|ChannelID|ChannelSecret|AppKey)="([^"]{8,})"')
NAME = re.compile(rb'(facebook|twitter|line|sharesdk)', re.I)
def mask(v):
    v = v.decode('utf-8', 'replace')
    return (v[:4] + '...' + f'(len={len(v)})') if len(v) > 8 else v
for apk in sys.argv[1:]:
    try:
        z = zipfile.ZipFile(apk)
    except Exception as e:
        print(f'[!] {apk}: {e}'); continue
    for n in z.namelist():
        low = n.lower()
        if not (low.endswith('.xml') or low.endswith('.json')): continue
        if 'sharesdk' not in low and '/assets/' not in low and '/res/raw/' not in low: continue
        try: data = z.read(n)
        except Exception: continue
        if not NAME.search(data) or b'Secret' not in data: continue
        for m in PAT.finditer(data):
            print(f'{os.path.basename(apk)}\t{n}\t{m.group(1).decode()}={mask(m.group(2))}')
```
```bash
python3 scan_oauth_cfg.py toobit_2.3.9_2391.apk apk_2.2.0_2201.apk apk_2.0.0_2001.apk
# 出值后单独 unzip -p <apk> assets/ShareSDK.xml 落盘原件（脱敏后再进报告）
```

## 三、成立判据（三条全过才报）
1. **格式像真密钥**：FB AppSecret = 32 位 hex；Twitter ConsumerSecret = 50 位 alnum；LINE ChannelSecret = 32 位 hex；FB 的 ConsumerKey 与 AppId 相同。
2. **非占位符**：不是 `1234567890` / `your_app_secret` / 空 / 全 0；`Enable="true"`。
3. **归属目标而不是 SDK demo**：`RedirectUrl`/`CallbackUrl`/`RedirectUri` 指向目标域名；跨 2~3 个发布版本值**逐字符一致**（长期复用 ⇒ 生产真实凭据）。

## 四、影响链（只用于定级，不要在未授权时真调）
- FB：`GET https://graph.facebook.com/oauth/access_token?client_id=<appid>&client_secret=<secret>&grant_type=client_credentials` → app access token；再以 `appsecret_proof = HMAC-SHA256(access_token, app_secret)` 作为应用身份调 Graph API。
- Twitter：`POST https://api.twitter.com/oauth2/token`，`Authorization: Basic base64(key:secret)`，`grant_type=client_credentials` → app-only bearer token。
- LINE：ChannelSecret 参与服务端 `code → token` 交换与 ID token 校验/签名场景。
- 结论边界：以上都是「**以该应用身份**」的能力；不包含用户 token、不含平台签名私钥/云 AK-SK/后台凭据，**不能直接登录用户或操作资金** → 定 medium（信息泄露/第三方凭据）。

## 五、失败与误判的常见原因
- 值是占位符或从 SDK 官方 demo 原样拷贝（回调域指向 sdk 厂商域即可排除）。
- 只拿到 debug/测试包；或 APK 是 WebView 壳、根本没接 ShareSDK（`unzip -l | grep -i sharesdk` 无命中）。
- 新版 ShareSDK 把值挪到 `res/values/strings.xml`、so 或加密配置里 → 需 `strings` / jadx 再找。
- 扫到大量 `*.xml` 但 Secret 出现在 `AndroidManifest.xml` 的 meta-data（第三方统计 key）→ 属另一类，别混为 OAuth 应用密钥。

## 六、阴性对照（同批扫描应有/不应有的）
本次同批 5801 个文件的扫描结果：**无**平台 PEM 私钥、**无**云存储静态 AK/SK、**无**后台/数据库/SMTP 凭据、**无**钱包助记词/keystore。只报 ShareSDK 这组第三方 OAuth 密钥，避免把 SDK 配置夸大成"平台私钥泄露"。
