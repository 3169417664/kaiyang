# 会员商城 www.szcp5w.cc 分发 APK：assets/y.x 以 MD5(MD5(包名)) 派生 AES-256 密钥 + 固定 IV 加密，静态解密即得后端域名与租户配置

## 一句话
从分发页 /app.html 下载的 x530021-adr-v100-TVc.apk 里，assets/y.x 是用「包名两次 MD5」派生的 AES-256-CBC 密钥 + 硬编码 IV 加密的配置块；离线解密即得后端 url、ltid、uaExt，dex 里的 hex→base64 字符串还可还原出两个外联域名。

## 前置
- 样本：https://www.szcp5w.cc/app.html 页面上的下载链（本轮样本 x530021-adr-v100-TVc.apk，sha256 5bafef9f…；换构建会变，先核对 hash）
- python3 + pycryptodome；无需设备、无需账号
- 只做静态分析；解密出的第三方域名只作情报记录，**不要对其发起请求**（超出本资产授权范围）

## 复现步骤
1) 取样本：
```bash
curl -sk --noproxy '*' "https://www.szcp5w.cc/app.html" -o app.html
grep -oE 'href="[^"]+\.apk"' app.html   # 或从页面 JS 里取下载链
```
2) 解包：
```bash
python3 -m zipfile -e x530021-adr-v100-TVc.apk out/   # 或 unzip
```
目标文件：`out/assets/y.x`（加密二进制，无文件头）。

3) 解密（关键参数全部来自样本自身，不要猜）：
```python
import hashlib, base64
from Crypto.Cipher import AES
from Crypto.Util.Padding import unpad

pkg = b"x154.x112.x186.x205"          # AndroidManifest 里的 package，逐字照抄
key = hashlib.md5(hashlib.md5(pkg).hexdigest().encode()).hexdigest().encode()  # 32 ASCII = AES-256
iv  = base64.b64decode("VHf9krzin6mfknctnhJ3zQ==")                              # 硬编码在 La3/d
ct  = open("out/assets/y.x", "rb").read()
pt  = unpad(AES.new(key, AES.MODE_CBC, iv).decrypt(ct), 16)   # 必须 unpad 成功（pad_ok=True）
print(pt.decode("utf-8", "replace"))
```
4) 判读明文：本轮得到 `url=https://205.186.112.154/`、`ltid=530021`、`uaExt` 等键值（键值对/JSON 形态）。
5) dex 字符串还原（可选）：
`strings out/classes.dex` 里先取十六进制串，hex→bytes 后再 base64 解码，得到 `wg.szcp5.shop/ymgate.php` 与 `g.yimenseo.net` 两条外联域名。

## 判据
- 命中：`unpad` 不抛异常且明文是合法 UTF-8 的配置结构（含 url/ltid/uaExt）；换 key/IV 任一字节都会 PKCS5 填充校验失败。
- 失败原因：① 包名不是 `x154.x112.x186.x205`（混淆过的包名要逐字复制，不能按点分段猜）；② 外层 MD5 用了大写 hex 或原始 digest 而非 hex 字符串；③ IV 忘记 base64 解码（直接当 16 字节字符串会长度不符）；④ 样本已换构建（先核对 sha256）。

## 复用建议
- 这是「原生 Java/AssetManager + 双层 MD5 派生」的形态，和 React Native/Hermes 的 assets/index.android.bundle 完全不同；不要套 kb#280 的 Hermes 流程。
- 通用顺序：先 `unzip -l` 找 assets 下的无扩展名大文件 → `file`/熵判断是否加密 → 从 dex 里 grep `AES`/`CBC`/`PKCS5Padding`/`MD5` 找派生链 → 用包名/常量做候选 key 爆破。
- 第三方域名（wg.szcp5.shop、g.yimenseo.net）仅记录，不主动探测。