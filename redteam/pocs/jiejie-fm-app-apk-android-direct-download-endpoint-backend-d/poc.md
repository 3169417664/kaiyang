## 漏洞本质
jiejie.fm 是纯静态落地引导页（Cloudflare 前置 + catch-all 路由），链路为：jiejie.fm → 5 个 CloudFront 跳转分发（d2d6sxm4kinuke / d1g2obrsnkt9m8 / d163ufowvm0sz8 / d3w20wce6ka3do / d16szfq8vcycv8 .cloudfront.net）→ `.vip` 落地页（appId JHA-056）。落地页 `/android`、`/ios` 匿名 302 到真实安装包下载路径，APK 内 `libapp.so`（Flutter AOT）明文内嵌后端 API 域与业务路由，构成完整暴露面。

## 前置条件
1. 公网可达 jiejie.fm / .vip 落地页（CloudFront 边缘即可）。
2. 无需任何账号/Token/Cookie。
3. 本机 unzip + strings（APK 分析用）。

## 复现步骤

### ① APP 直链下载
```bash
curl -sk -I https://<落地页域>/android     # → 302 Location: /023b72/android/261113-032901.apk
curl -sk https://<落地页域>/023b72/android/<版本>.apk -o app.apk
# 判据：HTTP 200 application/octet-stream，head -c 8 app.apk | xxd = PK\x03\x04
```

### ② 从 APK 提取后端 API 域与端点
```bash
unzip -o app.apk lib/arm64-v8a/libapp.so -d /tmp/so
strings -n 6 /tmp/so/lib/arm64-v8a/libapp.so | grep -aE 'https?://api\.'        # 6 个轮换 API 域
strings -n 6 /tmp/so/lib/arm64-v8a/libapp.so | grep -aE '^/(api|ai|live|mine|task|ping|diversion)/'  # 业务端点
```
判据：出现 `api.{hfnfzjjmqo,hyboqhvgyz,jgvyumixmg,ngavialfew,qzeiqzorkl,vllcbvemeb}.com`；业务端点含 `/api/app/ping/check`、`/api/eventTracking/batchReport.json`、`/ai/img/generate|hide|list`、`/diversion/match`、`/live/anchor/list|recom|watch/hsjj`、`/live/module/list/hsjj`、`/mine/drivegroup`、`/mine/privilege/consume`、`/ping/domain`、`/task/receive`。

### ③ 验证后端匿名可达
```bash
curl -sk "https://<api域>/api/app/ping/check" -H 'temp: test' -H 'X-User-Agent: pc'
```
判据：200 `{"code":200,"data":"<base64>","hash":true,"msg":"success"}`（密文响应，解密体系见同族 interfaceKey 条目）。

### ④ 轮换域/备份页泄露
```bash
curl -sk https://<落地页域>/release        # hex2bin 解码 → mmbky.vip / mmbky1.com / mmbky2.com
curl -sk https://dnc93cer.0v2zng-t1t1.icu/domains.js   # JUMP_CONFIG → 9 个 official.*-t1t1.cyou + fallback t1t1.com
```

## 失败常见原因
1. `/android` 直接 GET 拿不到包：先 `-I` 看 302 Location，再按实际路径下载（版本号/日期会变）。
2. strings 输出被 Flutter 框架噪声淹没：用 `grep -aE '^/api/|^/ai/|^/live/'` 锚定行首路由，避免误判。
3. API 域走 IPv6（2600:9000:... CloudFront）无 A 记录时，curl 需支持 IPv6 或走平台记录代理。
4. ping/check 返回 `data` 是 base64 密文不是明文：属正常，该响应加密层密钥另有一套（别拿 t1t1 管理后台 aa2ff4b8 密钥去解，会 MAC check failed）。