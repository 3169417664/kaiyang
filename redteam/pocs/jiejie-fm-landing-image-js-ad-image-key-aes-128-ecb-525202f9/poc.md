## 定位
jiejie.fm 落地页（.vip 域，appId JHA-056「妈妈不可以」）加载 `/assets/plugin/image.js`，其 `ImageLoader.fetchImageBlob(url, key)` 对 `.bnc` 结尾的广告图做 AES-ECB 解密，密钥来自页面 inline script 的硬编码常量 `var AD_IMAGE_KEY = "525202f9149e061d"`。

## 机制（已从生产源码逐行还原）
```js
// /assets/plugin/image.js（生产部署版）
static async fetchImageBlob(url, key) {
    const arrayBuffer = await ImageLoader.fetchImageArrayBuffer(url, key);
    return new Blob([arrayBuffer]);
}
static _fetchArrayBuffer(url, key) {
    // GET url -> arraybuffer
    const ASM = root.asmCrypto || root.asmcryptoMin;
    const uint8Array = new Uint8Array(xhr.response);
    const aeskey = new TextEncoder().encode(key);   // "525202f9149e061d" -> 16 字节 UTF-8
    const v2 = ASM.AES_ECB.decrypt(uint8Array, aeskey, true);  // AES-128-ECB
    resolve(v2.buffer)
}
```
密钥 `525202f9149e061d` = 16 个 ASCII 字符 = 16 字节 = AES-128 key。解密算法 AES-128-ECB（asmCrypto `AES_ECB.decrypt(data, key, true)`）。

## 调用点
落地页 inline script：
```js
var AD_LIST = [];
var AD_IMAGE_KEY = "525202f9149e061d";
// loadAdImages(): AD_LIST.forEach(item => {
//   if (src.endsWith('.bnc')) ImageLoader.fetchImageBlob(src, AD_IMAGE_KEY).then(...)
// })
```

## 复用方法
1. 抓落地页 HTML（正文被 hex2bin 包裹，先用 tools.js 的 hex2bin 解码）。
2. grep `AD_IMAGE_KEY` 拿 key；grep `\.bnc` 拿广告图 URL（通常来自 `AD_LIST`，服务端注入）。
3. 对 .bnc 响应做 AES-128-ECB 解密（key=该常量 UTF-8 字节），得明文图片（JPEG/PNG）。

## 边界（别夸大）
- 本例当前构建 `AD_LIST = []`，页面上无实际 .bnc 样本，故「解密明文图」未实测（无样本可解）；仅「密钥硬编码于生产前端 JS + 解密算法」已从部署源码还原。
- 影响：任何人可离线解密该落地页体系的加密广告素材（.bnc），属低危信息泄露/素材可还原，不涉及用户数据或后端密钥。
- 该 key 与库内 H5/APK 内容加密体系（id 682 的 interfaceKey/imgKey）是两套独立子系统，勿混淆。