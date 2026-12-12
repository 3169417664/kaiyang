# APK 静态分析：classes.dex 硬编码密钥（域名配置 AES / 阿里云 OSS AK-SK / 日志 AES）

适用：拿到官方 Android 安装包后，在**零账号、零网络交互**条件下把硬编码的对称密钥与云厂商凭据挖出来，
并用离线复算证明密钥真实有效（能解出合法明文、能复算出签名）。
凭据原文不入库，复现时从当版 APK 现取。

## 前置
- 官方 APK 匿名可下载（CDN/官网），classes.dex 未加壳（能读到明文 const-string）
- python3 + openssl；全程本地/离线
- 边界：只用离线 HMAC/解密自证；**不要**对第三方 SDK 厂商的 OSS/S3 桶发真实请求（越权）

## 1) 取包（大包按 range 只取中央目录 + 目标条目）
curl -sS -H 'Range: bytes=-65536' -o tail.bin 'https://<CDN>/<path>.apk'
# 读 EOCD 得 zip 中央目录，按 local_header_offset+compressed_size 取 classes.dex（CRC 校验）
# 判据：PK\x03\x04；classes.dex usz 几十 MB

## 2) 定位密钥与调用点（不必完整反编译，按字符串 + 方法名索引即可）
python disasm.py <dex> 'APPConfig;' initBaseLibConfig
# 期望：const-string '<ordId>'  -> Config->setOrdId
#       const-string '<domainsKey>' -> Config->setDomainsKey
#       const-string '<base64 blob>' -> utils/r;->a(blob, ordId + "." + domainsKey)
# 若只见拼接或被拆分：在字符串表里按邻接关系找（同段代码的字面量通常相邻）

## 3) 域名配置 AES：派生 + 离线解密（判据是"能解出合法 JSON"）
# 从 utils/r;->b 还原：MD5(ordId + "." + domainsKey).hex[8:24] 的 ASCII 字节 = AES-128 key
python3 - <<'PY'
import hashlib, base64
from Crypto.Cipher import AES   # 或改用 openssl CLI
ord_id       = '<ordId>'        # 例：数值型租户号
domains_key  = '<domainsKey>'   # 从 dex 现取
blob         = base64.b64decode('<base64_blob>')
k = hashlib.md5((ord_id + '.' + domains_key).encode()).hexdigest()[8:24].encode()
pt = AES.new(k, AES.MODE_ECB).decrypt(blob)
pt = pt[:-pt[-1]]               # 去 PKCS5 padding
print(pt.decode())
PY
# 等价 openssl（key 为其 ASCII 的 hex）：
#   printf %s '<md5hex[8:24]>' | xxd -p
#   openssl enc -d -aes-128-ecb -K <该 hex> -in blob.bin
# 判据：解出 {"normal":[{"domain":"<业务域名>","level":2}]} 这类合法 JSON
# 阴性对照：不拼 "<ordId>."，只用 domainsKey 派生 → bad decrypt（证明拼接关系成立）

## 4) SDK 内嵌的云存储长期 AK/SK
python disasm.py <dex> 'xinstall/a/a$e;' s
# 期望同一方法内出现：AccessKeyId / AccessKeySecret / bucket / .oss-<region>.aliyuncs.com / 'OSS ' / 'PUT\n\n'
# 验证只看离线签名：HMAC-SHA1(SK, "VERB\n\n\n<Date>\n/<bucket>/<object>") 与样本一致即可，不要真发请求
# 说明：这类桶通常属 SDK 厂商（日志回传），影响面按"凭据泄露 + 越权写入风险"定级，别夸大成资金通道

## 5) 日志加密密钥
python disasm.py <dex> 'utils/k;' e
# 找 AES-256 key（64 hex）与 marsxlog 初始化调用点

## 失败时的常见原因
- APK 是 split / App Bundle：base.apk 里没有目标 dex，要合并 split_config.*.apk 的 dex
- 加壳或字符串加密：const-string 为空或运行时解密 → 需动态脱壳或 hook，静态路线不成立
- R8 字符串池化/拼接：单条 const-string 看不全，要顺着 invoke 链看 StringBuilder.append
- dex 方法偏移随版本变：脚本别写死 code_off，按字符串/方法名索引定位

## 影响与后续
- 域名配置 AES key 泄露 → 可离线解开/伪造配置下发内容（域名列表、开关），本目标已双向自证
- 云存储 AK/SK → 若桶策略允写，可投递/覆盖日志对象（属 SDK 厂商资产，需授权后才验）
- 日志 AES key → 可解开本地/上报日志，提取设备与用户行为字段