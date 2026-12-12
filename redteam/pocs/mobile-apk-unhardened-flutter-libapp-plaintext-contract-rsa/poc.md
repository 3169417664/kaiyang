# 未加固 Flutter APK：libapp.so 明文契约提取

## 一、原理与前提

Flutter 应用的业务 Dart 代码会被编译进 `lib/<abi>/libapp.so`（Dart AOT snapshot）。
**只要 App 没做加固/壳/加密**，该文件就是标准 ELF，所有字符串常量（URL、路径、字段名、
PEM 公钥、加密算法名、`package:<app>/src/...dart` 源文件路径）全部明文可读，
不需要 frida、不需要反编译、不需要真机。

黑产/银行类 App 常见规律：**早期版本不加固，后期版本才引入加固**。
因此去找「公开渠道还能下到的旧版本」比逆向最新版便宜得多。

前置条件：
- 能访问 APKPure / APKMirror / 各类镜像（或目标自有下载页）
- 本地有 `curl` `unzip` `strings` `file`（Linux/macOS；Windows 用 git-bash/WSL）
- **不需要**任何账号、凭据、设备，也**不需要**碰目标主机（纯离线静态分析）

## 二、取旧版安装包

APKPure 支持用 `versionCode` 精确指定版本（versionCode 不一定等于展示的版本号）：

```bash
# 例：包名 com.vendor，目标 versionCode 10604
curl -sS -L -A 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36' \
  -o app_old.apk 'https://d.apkpure.com/b/APK/<PKG>?versionCode=<VERSION_CODE>'
```

注意点：
- 大包（200MB+）经常在中间被掐断。先看 302 的 `Location`，然后带 `-C -` 续传：
  ```bash
  curl -sSI -A '<Chrome UA>' 'https://d.apkpure.com/b/APK/<PKG>?versionCode=<VC>' | grep -i '^location:'
  curl -sS -L -C - -A '<Chrome UA>' -o app_old.apk '<上一步的 URL>'
  ```
- 完整性校验：文件大小应为 200MB 量级（本例 233,500,840 字节），`unzip -t app_old.apk`
  必须无 error。**不要**用被截断的包下结论。
- 把同一 App 的**较新版本**也下一份，用于第三步的差分对照。

## 三、判定是否加固（最关键的一步）

```bash
unzip -q app_old.apk -d x_old
find x_old -name '*.so' | sort
file x_old/lib/arm64-v8a/libapp.so
ls -l x_old/lib/arm64-v8a/libapp.so
ls x_old/assets/flutter_assets/AssetManifest.json   # Flutter 判据
```

判据表：

| 现象 | 结论 |
|---|---|
| `libapp.so` 是 ELF、十几 MB 级（本例 17,433,520 B），同目录有 `libflutter.so` + `assets/flutter_assets/` | **未加固**，可直接 strings |
| 找不到 `lib/` 目录，`.so` 只在 `assets/<random>/<hash>/arm64-v8a/libapp.so`，且只有十几 KB、`file` 说 "data" | 已加固（进入解密加载器），静态读不到明文 |
| `libapp.so` 是 ELF 但只有几百 KB | 可能只是壳/loader，业务快照在别处或加密 |

版本差分示例（同一包）：

```bash
unzip -l app_new.apk | grep -E ' lib/|\.so$'
# 新版仅：assets/a0rjgdfbjd8fhfglkew6/c6b7d397a038adcc/arm64-v8a/libapp.so（17,025 字节，无 ELF 魔数）
```
→ 说明加固是在这两个版本之间引入的，**旧版是唯一可读快照**，
同时也说明「服务端契约在旧版世代就已成型」，可以直接拿旧版契约打现网。

## 四、分桶提取（不要一次 grep 全文件，按语义分桶）

先落一份全量字符串，后面所有分析都基于它，省时且可复核：

```bash
strings -a -n 6 x_old/lib/arm64-v8a/libapp.so > s_libapp.txt
```

### 1) API 基址（生产 / 测试 / 开发三套通常一起出现）

```bash
grep -aoE 'https://[A-Za-z0-9.-]+\.[a-z]{2,}/[A-Za-z0-9/_.-]*(mobile|api|app)[A-Za-z0-9/_.-]*/v[0-9.]+/' s_libapp.txt | sort -u
```
本例命中三条：
```
https://api.<DOMAIN>/<corp>/public-general/public/canales-individuos/mobile-individuos/v1.0/
https://apitst.<DOMAIN>/<corp>test/public-general/public/canales-individuos/mobile-individuos/v1.0/
https://apidev.<DOMAIN>/<corp>dev/public-general/public/canales-individuos/mobile-individuos/v1.0/
```
> 测试/开发域名的路径前缀往往只是 `test`/`dev` 后缀替换，能反推现网路径规则。

### 2) 业务端点（改密 / 找回 / 双因子状态机）

```bash
grep -aoE '(autenticar/[a-z_-]+|individuo/[a-z_-]+|doble-factor/[a-z_]+|mensajes/verificar/[a-z{}]+|/v[0-9]+/usuarios)' s_libapp.txt | sort | uniq -c | sort -rn
```
本例命中：`autenticar/usuario-clave`、`autenticar/clave-canales`、`autenticar/biometricamente`、
`individuo/usuario-clave`、`individuo/clave-canales`、`individuo/clave-doble-factor`、
`individuo/datos[,-contacto,-personales]`、`doble-factor/{envia_sms,sms,validar_biometria}`、
`mensajes/verificar/{mail,otp,telefono}`、`/v3/usuarios`。

### 3) Dart 源文件树（=`架构图`，比端点更有价值）

```bash
grep -aoE 'package:[A-Za-z0-9_]+/src/[A-Za-z0-9/_.-]+\.dart' s_libapp.txt | sort -u
```
本例得到 `package:app/src/login/api/post_autenticar_usuario_clave.dart`、
`patch_clave_canales.dart`、`post_reset_user_method.dart`、
`views/forgot_pass_user/{recover_pass_add_password,recover_pass_channel_key,recover_pass_sms_verification,welcome_reset_pass_user}.dart`、
`shared/core/supervielle_encryption.dart` 等 ——
从文件名即可读出「改密三因子：SMS / 软令牌 / 渠道口令」的状态机结构。

### 4) 加密组件与内嵌公钥

```bash
grep -aoE 'AES_CBC_PKCS7Padding|aes(128|256)-CBC|AesHeader|RSAES-OAEP|EncryptOAEPRequestObjectBuilder|fast_rsa/bridge/binding\.dart' s_libapp.txt | sort -u
grep -a -A3 'BEGIN PUBLIC KEY' s_libapp.txt | head -20
```

判据：出现 `-----BEGIN PUBLIC KEY-----` + base64 块（2048-bit RSA 常见长度 `MIIBCgKCAQEA...IDAQAB`）
即 App 内置了服务端请求信封公钥。配合 `AES_CBC_PKCS7Padding` / `RSAES-OAEP` 可确定信封结构：
**AES-CBC/PKCS7 加密 body + RSA-OAEP 加密 AES key/header**。

## 五、命中判据（三条同时满足才叫「契约泄露」）

1. 能从公开渠道取到 `libapp.so` 为 ELF 的版本，且 `strings` 出现**现网** API 基址（不是只有测试域名）；
2. 出现 App 专属业务端点集合（登录 / 改密 / 找回 / 双因子），且端点前缀与第 1 条的基址能拼成完整 URL；
3. 出现内嵌公钥 + 信封算法名（或 Dart 文件中明确有 encryption 模块）。

## 六、后续利用的正确姿势（避免误判）

- 契约到手后可以**离线**用同一信封算法构造请求，直接打现网 `autenticar/*`、`mensajes/verificar/*`，
  用于验证「旧版契约是否仍在现网生效」（实测常仍生效，因为服务端很少跟随客户端加固）。
- 但**改密成功 ≠ 仅凭契约**：`doble-factor/*`、`mensajes/verificar/otp`、`clave-doble-factor` 说明
  仍有 SMS/OTP/软令牌服务端因子。契约泄露只降低「协议成本」，不等于认证绕过。
  定级时按 medium（信息泄露）而不是 critical。
- 有价值的衍生面：`/v3/usuarios`、`individuo/datos*`、`mensajes/verificar/{mail,telefono}`
  这类「按用户标识取数/触发发送」的端点，才是可能直接出数据的点（需单独做鉴权测试，
  注意触发短信/邮件属外部副作用，必须限流并避免骚扰真实客户）。
- 测试/开发基址（`apitst`/`apidev`）若可从公网访问，往往是弱鉴权环境，优先测。

## 七、失败原因排查

| 现象 | 原因 / 处理 |
|---|---|
| `unzip -t` 报错、文件明显小于预期 | 下载被截断 → 取 302 Location 后 `curl -C -` 续传，校验大小 |
| `libapp.so` 只有十几 KB、`file` 显示 data | 该版本已加固 → 换更旧版本（versionCode 递减试）；或走动态脱壳（成本高很多） |
| `strings` 里全是乱码、没有 URL | Dart AOT 字符串可能被压缩/打包在快照里；先确认是否 ELF 且体积够大；换 `strings -a -n 4`，并用 `grep -a` 强制文本模式 |
| 有 URL 但全是第三方 SDK（Google/Firebase/Sentry） | 业务串在 `package:<app>/src/` 附近，用第三节的 Dart 路径 grep 反查；或按 `libapp.so` 内字符串的邻接关系定位（Dart 字符串表接近源码顺序） |
| 找不到 PEM | 公钥可能来自运行时下发（settings.json 等），那走前端配置泄露路线，不要硬找 |
| APKPure 返回 403/验证页 | 换 UA、换镜像（APKMirror/APKPure 各区域域名）、或找目标自有 `/download` 页 |
| 只拿到 x86/armeabi 的 so | 只要 `arm64-v8a` 或任一 abi 的 libapp.so 即可，内容一致 |

## 八、环境注意

- 纯离线分析，`curl` 只访问 APK 分发站，不要对目标 API 发未授权探测请求（除非在授权范围内）。
- 本机挂代理时下载 APK 无妨；但对目标 API 做验证时必须 `--noproxy '*'`，否则代理页会造成假 200/假 404。
- 原始产物建议留档：`x_old/`、`s_libapp.txt`、`app_src_paths.txt`、`sha256_all.txt`，便于复核与交付。