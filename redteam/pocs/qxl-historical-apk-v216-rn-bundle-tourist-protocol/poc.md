# 官方下载域历史 APK 明文还原 tourist 协议全链

## 前置条件
- curl --noproxy 直连（走代理会 TLS 中断）
- 必须带浏览器 UA（缺 UA 回 403）

## 复现步骤

### 1. 拉取历史版本 APK（无需镜像站）
```
curl --noproxy '*' -A 'Mozilla/5.0' -O https://download.shurongdai.cn/qxl_v2.16.0_gwmain1.apk
```
判据：200 OK，71270436 bytes，ETag 存在，Server openresty/1.9.3.2。
官方域直接托管全部历史版本 v2.3.0–v2.19.4（仅 v2.13/v2.17/v2.1 404）。镜像站（apkpure 等）会被 Cloudflare 挑战拦截，不必再走。

### 2. 解包 RN bundle 并定位协议
```
unzip a_v2.16.0.apk assets/index.android.bundle
grep -o 'getEncryptKey\|blurString\|UNITE_PRODUCT_TOURIST\|uniteProduct' assets/index.android.bundle
```

### 3. tourist 协议全链（Metro __d 模块 419/420，明文 JS）
```
s = Date.now();
key = await NativeModules.getEncryptKey(1);      // key 的 Part1 仍在 native（j2c dex 壳仅存字符串池、方法体被抽空）
u = aesEncrypt(String(s), key);
sign = md5(u + blurString);
POST {timestamp: s, appId: '17', data: u, sign} → https://<pluto域名>/v1/tourist/index/uniteProduct
```
- blurString = `dfgd5rd6g2dfgdf3r8df74vxdgse3gr7s5fsd2`，appId=17，weChatMiniId=gh_858226293198
- 版本比较 >=2.14.0 才走 tourist 协议；否则走 GET /v1/index/uniteProduct
- assets/key/*Part2 分片密钥：Common=ARA26C, PlutoNet=FGDEBC, PlutoSign=FFHGQK, Slog=Fwnw7p, Victoria=7w2hOameCkR}，与 v2.14.0/v2.19.4 逐字节一致（密钥自 v2.14 引入后从未轮换），RSA Part2 分片亦在。

## 加固情况（假设证伪）
- ≤v2.10：360加固 libjiagu；v2.12+：通付盾。
- 对 v2.3/v2.4/v2.9/v2.10/v2.14/v2.16 逐个解包验证：**无任何版本存在 NativeNet/NativeCommon 的 Java 明文实现**——"早期版本未上加固"假设证伪。

## 关键增量（对黑盒拼钥路线）
- Part2 跨版本恒定 + blurString 已确认 → getEncryptKey(1) 完整密钥的候选空间锁定在 Part1 拼接方式本身。
- 离线复现 getEncryptKey(1) 完整密钥的堵点不变：Part1 仍在 native。

## 失败常见原因
- 走代理拉 APK：TLS 中断，加 --noproxy '*'。
- 不带 UA：403。
- 试图从旧版本找明文 Java 协议实现：不存在，全部加固，直接看 v2.16 RN bundle。

## 证否条件
若 v2.19.4 bundle 的 blurString/tourist 路径与 v2.16 不一致，则"协议跨版本不变"结论作废（本轮 v2.19.4 bundle 读取超时未完成比对，后续需补）。