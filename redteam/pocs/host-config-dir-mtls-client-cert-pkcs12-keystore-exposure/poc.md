# 宿主应用配置目录中的上游 mTLS 客户端证书/私钥（JKS / PFX）

## 适用面
- 目标主机运行着与银行/支付清算机构对接的 Java 或容器化应用，配置集中挂载在宿主目录
  （本例 `/etc/docker/prod/parametros/`）。
- 目录内有 `link/truststore.jks`、`coelsa/cert/*.pfx` 这类 **PKCS#12 容器**，以及引用其口令的
  `MV_Link.yml` / `MV_Coelsa.yml` 之类配置。
- 前置：已取得该宿主 root，或至少对该目录的读权（SSH 密钥、webshell、任意文件读均可）。

## 为什么算「凭证泄露」而不是普通配置泄露
PKCS#12 容器里的 `Shrouded Keybag` 条目是**带私钥的客户端证书**。拿到容器 + 口令 = 拿到私钥，
可以对上游 mTLS 接口无条件以该机构客户端身份发起请求，不依赖任何在线口令、验证码或会话。

## 0) 定位（先确认入口与读权）
```bash
ssh -i <KEY> -p <PORT> <USER>@<HOST>
id; hostname
ls -la /etc/docker/prod/parametros/
find /etc/docker/prod -maxdepth 4 -type f \
  \( -name '*.jks' -o -name '*.pfx' -o -name '*.p12' -o -name '*.yml' -o -name '*.properties' \)
```
判据：出现 `*.jks` / `*.pfx`，且同目录或近层有 yml/properties 引用 `*_pass`。

## 1) 先找口令，不要盲爆
```bash
grep -Ei 'pass|secret|clientId|clientSecret|user' /etc/docker/prod/parametros/*.yml
```
典型形态：
```yaml
link_jks_pass:  ${LINK_JKS_PASS:<BASE64_CIPHERTEXT>}
coelsa_pfx_pass: ${COELSA_PFX_PASS:<BASE64_CIPHERTEXT>}
echeq_clientId: ...
echeq_clientSecret: ...
```
`${VAR:<default>}` 里的 default 就是「加密后的默认口令」——很多实现只是可逆编码，不是哈希。

## 2) 口令还原（DESBase64，可逆）
- 在同一个应用 WAR/class 里找解密实现（常见类名 `DESUtil` / `EncryptUtils` / `Crypt`），
  硬编码的 DES 密钥就在类常量或配置里。
- 用反编译得到的算法/密钥对密文做离线还原（DES + Base64，非单向）。
- 判据：还原出的明文能让下一步 `openssl pkcs12` 通过 MAC 校验。错口令会直接报
  `Mac verify error`。
- 若应用已在本机运行，也可用同版本 JAR 直接调其解密方法，避免手写算法。

## 3) 判断容器里是否真有私钥（关键一步）
```bash
openssl pkcs12 -in <store>.jks -nokeys -info -passin 'pass:<PASSPHRASE>'
```
四条同时成立才认定「可冒充身份」：
1. `MAC: sha1, Iteration <n>` → 口令正确；
2. 每条 `Shrouded Keybag: pbeWithSHA1And3-KeyTripleDES-CBC` → 该条目**带私钥**
   （只有 `certBag` 的信任库不能冒充）；
3. `subject=` 显示机构与用途，`friendlyName` 能区分生产/测试证书；
4. `notAfter` 未过期。

PFX 同法（口令含 `$` `*` `!` `:` 时一定用单引号）：
```bash
openssl pkcs12 -in <cert>.pfx -nokeys -info -passin 'pass:<PASSPHRASE>'
```
判据：`MAC length: 20` + 正常打印 subject/issuer → 口令有效。

多条目时按 friendlyName + 有效期挑生产证书，忽略已过期/测试条目。

## 4) 只读边界（重要）
- 只用 `cat` / `id` / `openssl pkcs12 -nokeys -info`。
- 不要 `-nodes` 导出私钥文件、不要改权限、不要改配置、不要启停容器。
- 未对上游实发 mTLS 请求时，「该客户端证书当前是否被上游接受」属**未判定**；
  报漏洞时应写「材料完整、可冒充」，不要写「已成功冒充」。

## 失败时的常见原因
| 现象 | 原因 |
|---|---|
| `Mac verify error` | 口令不对：DES 密钥取错、密文截断、多套了一层 base64 |
| `No such file` | 容器路径在容器内而非宿主，先 `find / -name '*.jks' 2>/dev/null` |
| 只有 `certBag`、无 `Shrouded Keybag` | 这是信任库（CA 列表），不能冒充客户端 |
| `notAfter` 已过期 | 只能证明历史泄露，不能直接利用 |
| 有私钥但上游拒绝 | 上游可能还绑定来源 IP / 额外 clientId+secret，需进一步确认 |

## 材料清单（复现所需）
- 宿主读权（root 或该目录读权）
- 配置目录路径 + 容器文件名
- 口令密文所在 yml 字段名 + 应用 WAR 内解密实现
- 容器口令（还原后）、每条 keybag 的 friendlyName / subject / notAfter