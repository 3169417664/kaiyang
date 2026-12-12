# 365 客户端 365qb.apk 内置未加密 RSA 私钥（assets/api_private.pem，裸 base64 PKCS#8）

> 通用化写法：`<DISTHOST>` = APK 直链分发域，`<APKNAME>` = 安装包文件名。
> 密钥一律从**本次**下载的包现取，不要跨构建/跨品牌站套用（不同白标站不是同一把，且同一站会随构建轮换）。

## 1. 结论

1. 分发口是**直链 + 任意 token 值**：`GET https://<DISTHOST>/<APKNAME>.apk?token=<任意值>`，零账号/零 Cookie 即得 200，`Content-Type: application/vnd.android.package-archive`，约 60MB，首字节 `PK\x03\x04`。
2. 包内 `assets/api_private.pem`（844B）是**无 PEM 头**的裸 base64，`base64 -d` 后为 633B DER，头部 `30 82 02 75 02 01 00` 即 **PKCS#8 PrivateKeyInfo**。
3. `openssl pkey -inform DER -text` 能完整解析出 **1024-bit RSA 私钥**的全部参数（modulus / privateExponent / prime1 / prime2 / exponent1 / exponent2 / coefficient），不是公钥、不是占位符、不是空壳。
4. 同包另有 `assets/api_public.pem`（216B，另一把 1024-bit 公钥）；`classes*.dex` 中存在 `api_private.pem`、`SHA256withRSA`、`RSA/ECB/PKCS1Padding` 字符串，说明代码按该文件名加载密钥，且很可能同时用于**签名**与**响应解密**。
5. 定级说明（务必照写，别越界）：私钥的线上用途未取得配对密文/签名样本验证，故只按**硬编码凭据泄露 / 制品打包卫生**上报（CVSS 以 C:I 计），**不声称**已构成认证绕过或可解密线上流量。证伪条件：若该文件 openssl 解析失败，或实为公钥/示例文本，则结论不成立。

## 2. 前置条件

| 项 | 要求 |
|---|---|
| 网络 | 分发域公网可达；**必须 `--noproxy '*'`**（有系统代理/TUN 时，代理挑战页会造出假 200/假 APK） |
| 凭据 | 零账号、零 Cookie、零 token（URL 上 `?token=` 必填但内容任意） |
| 工具 | curl / unzip（或 python3 `zipfile`）/ base64 / openssl / strings |
| 边界 | 只做离线解包与只读解析；**不要安装或运行该 APK**；不要用私钥去打线上签名/解密以外的写操作（需单独授权） |

## 3. 复现步骤

### 3.1 取包

```bash
curl -sk --noproxy '*' -o 365qb.apk \
  'https://<DISTHOST>/<APKNAME>.apk?token=anything'
ls -l 365qb.apk
head -c4 365qb.apk | xxd        # 期望 50 4b 03 04
```
判据：HTTP 200 + `Content-Type: application/vnd.android.package-archive` + 几十 MB + `PK\x03\x04`。三者缺一先怀疑被代理/挑战页劫持。

### 3.2 找包内 pem

```bash
unzip -l 365qb.apk | grep -iE 'assets/.*\.pem|assets/.*\.(bin|dat|json)'
# 期望：assets/api_private.pem（844B）、assets/api_public.pem（216B）
```

### 3.3 提取（不改动原包）

```bash
python3 -c "import zipfile;open('api_private.pem','wb').write(zipfile.ZipFile('365qb.apk').read('assets/api_private.pem'))"
cat api_private.pem | head -c 60; echo
```
现象：内容形如 `MIICdQIBADANBgkqhkiG9w0BAQEFAASCAl8wggJb...`（此处仅示前缀，完整私钥不入库），**没有 `-----BEGIN ...-----` 头**，所以 `grep BEGIN PRIVATE KEY` 会漏。

### 3.4 验真：是完整私钥吗（关键判据）

```bash
tr -d '\r\n' < api_private.pem | base64 -d > priv.der
xxd priv.der | head -3          # 期望 30 82 02 75 02 01 00 ...（PKCS#8）
openssl pkey -inform DER -in priv.der -noout -text
```
必须看到：
```
Private-Key: (1024 bit)
modulus: 00:9b:3f:e9:... (1024 bit)
publicExponent: 65537 (0x10001)
privateExponent: ... / prime1: ... / prime2: ... / exponent1: ... / exponent2: ... / coefficient: ...
```
只有 `modulus` + `publicExponent` ⇒ 那是公钥，结论不成立。

### 3.5 确认代码使用面

```bash
unzip -p 365qb.apk 'classes*.dex' | strings | grep -E 'api_private|api_public|SHA256withRSA|RSA/ECB/PKCS1Padding'
```
命中即说明：代码按 `api_private.pem` 加载密钥；`SHA256withRSA` 指向签名场景，`RSA/ECB/PKCS1Padding` 指向解密场景。这两者的存在只是「用途线索」，不等于已证线上可用。

### 3.6 若要把「泄露」升级为「可用」（需授权，可选）

- 解密：抓一条 App 收到的加密响应 body，按密钥块长 128 字节分块 `PKCS1_v1_5.decrypt` 后拼接/urldecode，解出明文 JSON 即证明响应加密对这一私钥完全透明。
- 签名：抓一条已签名请求，用该私钥 `SHA256withRSA` 复算并与服务端接受结果比对。
- 只有上述任一成立，才可把定级从「硬编码凭据泄露」扩写到「认证绕过 / 数据泄露」。

## 4. 失败排查

| 现象 | 原因 / 处理 |
|---|---|
| 200 但 body 是 HTML 挑战页 | 走了系统代理；加 `--noproxy '*'`（requests: `Session.trust_env=False`） |
| 403/404 | token 参数必须存在但内容任意；换主站同源直链/其它镜像分发域 |
| `unzip` 里没有 pem | 拿到渠道包、旧构建或加固包；换官方包，或 `unzip -l` 全量看 `assets/` 下别的 `.pem/.cer/.bin` |
| `grep -i 'BEGIN PRIVATE'` 无命中 | 本站私钥是**裸 base64**，检查 `unzip -l` 而非 grep 头 |
| `base64 -d` 报错 | 内容可能是 base64url 或带 CRLF；先 `tr -d '\r\n'`，必要时 `tr '_-' '/+'` |
| `openssl pkey` 报错 | 是公钥/证书/示例文本，不成立（用 `has_private()` 或看 text 输出判定） |
| 私钥解不开线上响应 | 密钥已轮换——每包现取，不要跨版本/跨品牌站复用；本条目只断言「包内私钥泄露」 |

## 5. 与同类条目的关系

- 同任务下另一实例（不同品牌、不同分发域）见 `hdpay-android-apk-assets-rsa-privatekey-oauth-client-unauth`（kb 39490）：那边是 848B **带 PEM 头**的私钥 + 未鉴权 `/download/data` 分发接口 + 硬编码 OAuth2 client，且已实测可解网关密文。
- 本条差异：① `?token=` 直链无需分发接口；② 私钥为 844B **裸 base64** 无 PEM 头（易被 grep 漏检）；③ **未**验证线上可用性，故只按凭据泄露定性。
- 白标钱包/交易所系的 APK 打包卫生问题是共模：凡官方分发 APK，先跑一遍 `unzip -l | grep -i pem` + `openssl pkey -text`，成本极低、命中率高。