# 生产 APK 用 Android Debug 调试证书签名 → 更新链信任锚非发布密钥

## 一句话判据
匿名拉「更新接口下发的生产 APK」→ 解 APK Signing Block 的 v2/v3 签名块 → 签名证书 subject = `CN=Android Debug, O=Android, C=US`、`serial=0x1`、RSA2048、随机默认 `notAfter≈2056-08`（Android SDK 自带 debug.keystore 的特征）。Android 对**同包名更新**的完整性校验以该证书为锚，因此任何持有公开 debug keystore（`~/.android/debug.keystore`，口令 `android`/`androiddebugkey`）的人都能签出被存量客户端接受的"更新包"。

## 前置
- 无需账号/Token，更新接口与制品 CDN 均匿名可达（本目标：`GET /api/v1/app/version?platform=android`）。
- 本地 `python3` + `cryptography`；或 JDK `apksigner verify --print-certs`。
- 有系统/记录代理时必须 `curl --noproxy '*'` / `requests(trust_env=False)`，否则 CDN 回代理页导致"下载到假 APK"。

## 步骤 1：匿名拿更新元数据（取 apkUrl，不猜路径）
```bash
curl -sS --noproxy '*' "https://<app-host>/api/v1/app/version?platform=android"
# 期望 200：{"versionName":"...","versionCode":N,"apkUrl":"https://<cdn>/downloads/xxx.apk?v=N","status":"PUBLISHED"}
```

## 步骤 2：下载制品并记指纹（证明拿到的就是接口指向的本体）
```bash
curl -sS --noproxy '*' -D h.txt -o app.apk "https://<cdn>/downloads/xxx.apk?v=N"
grep -iE '^(http/|content-type|content-length|etag|last-modified)' h.txt
sha256sum app.apk
# 判据：200 + content-type: application/vnd.android.package-archive + 体积与 content-length 一致
```

## 步骤 3：解析签名块（核心判据）
```bash
python3 apk_sigblock.py app.apk outdir
```
要点：**不要**只看 `unzip -l | grep META-INF`。v2/v3 签名没有 `.SF/.RSA` 文件，必须读 EOCD → 中央目录前 24B 里的 `APK Sig Block 42` → pair id `0x7109871a`(v2) / `0xf05368c0`(v3)。证书在 signed-data 的 certificates 段，是裸 X.509 DER。

判定成立（三条同时）：
1. 签名块里存在 v2/v3 pair，且 `META-INF/*.SF` 不存在（仅 v2 签名）；
2. `subject == issuer == C=US,O=Android,CN=Android Debug`；
3. `serial == 0x1`（配 RSA2048 + 2056 年到期 = 默认 debug.keystore；serial 非 1 但 CN=Android Debug 仍属同类问题，需交叉看 keystore 来源）。

记录证书 SHA-256（base64，与 `apksigner --print-certs` 的 "certificate SHA-256 digest" 同口径）：
```
openssl x509 -in outdir/apk_cert1.der -inform der -noout -text
openssl x509 -in outdir/apk_cert1.der -inform der -noout -fingerprint -sha256
```

## 步骤 4：定级与边界（必做，决定 medium 还是 high/critical）
"签名锚是 debug 证书" 本身只说明**更新完整性信任根错位**。要升到"可投递篡改包"，必须再证明下列任一环可写：
- 制品可写：`PUT /downloads/probe.txt`、`DELETE`、`MOVE`、目录 `GET /downloads/`；观察 200/201/204 vs 405/403；看响应头有无 OSS/S3/MinIO 特征（`x-oss-request-id`/`server: AmazonS3`/`x-amz-*`）。
- 元数据可写/可投毒：更新接口是否接受写、版本 JSON 是否可取可缓存（缓存键不含版本号时可尝试缓存投毒）。
- 分发域是否可接管（过期域名、可抢注 CDN、可写 bucket）。

全部封死（本目标：PUT/DELETE 全 405、目录 403、无对象存储头、元数据只读）→ **未完成端到端投递，按"更新链完整性弱点"报 medium**，不要写"可下发任意更新包"这种未验证结论。

## 常见假阴性/失败原因
| 现象 | 原因 |
|---|---|
| 「无 APK Signing Block」 | 只拿到 v1 签名（老 APK）或下载的是 HTML/代理页；先比 `file app.apk` 与 sha256 |
| 解出的证书 CN 是发布者但 sha256 与官网免责声明不一致 | 目标换了密钥，或你是从镜像/第三方分发站取的包；务必用更新接口给的 apkUrl |
| `apksigner` 报 `Missing AndroidManifest.xml` | 抽出来的不是完整 APK（Range 截断下载），重下全量 |
| 签名块首尾长度不一致 | 下载截断，按 content-length 校验 |
| 多个 signer | v3 支持轮换，逐张看；任意一张是 debug 证书即成立 |

## 适用范围
移动端金融/交易所/钱包类客户端；凡"更新接口下发 APK + 客户端以签名证书为更新信任锚"的产品都适用。同类可扩展：APK 用自签测试证书、证书与官网公布的发布指纹不符、v3 轮换线被塞入攻击者证书、iOS mobileconfig/enterprise 描述文件同类信任锚问题。

## 附：解析脚本 apk_sigblock.py
```python
#!/usr/bin/env python3
# apk_sigblock.py — 只读解析 APK Signing Block，导出 v2/v3 签名者证书并判定是否 Android Debug 调试证书
# 用法: python3 apk_sigblock.py target.apk [outdir]
# 依赖: python3 + cryptography (pip install cryptography)；无 cryptography 时只 dump DER 文件
import sys, os, struct, base64, hashlib

MAGIC = b"APK Sig Block 42"
V2_ID = 0x7109871a
V3_ID = 0xf05368c0
V31_ID = 0x1b93ad61

def find_eocd(d):
    # EOCD 最小 22B，注释最长 65535
    start = max(0, len(d) - 22 - 65535)
    i = d.rfind(b"PK\x05\x06", start)
    if i < 0:
        raise SystemExit("[-] 找不到 EOCD，可能不是 zip/apk")
    cd_size = struct.unpack_from("<I", d, i + 12)[0]
    cd_off = struct.unpack_from("<I", d, i + 16)[0]
    return i, cd_off, cd_size

def parse_signing_block(d, cd_off):
    if cd_off < 32:
        raise SystemExit("[-] 中央目录偏移过小，无签名块空间")
    magic = d[cd_off - 16:cd_off]
    if magic != MAGIC:
        raise SystemExit("[-] 中央目录前 16B 不是 '%s'（该 APK 无 APK Signing Block：v2/v3 均无）" % MAGIC.decode())
    sz_end = struct.unpack_from("<Q", d, cd_off - 24)[0]
    block_start = cd_off - sz_end - 8
    sz_begin = struct.unpack_from("<Q", d, block_start)[0]
    if sz_begin != sz_end:
        raise SystemExit("[-] 签名块首尾长度不一致（%d vs %d），文件可能被截断" % (sz_begin, sz_end))
    pairs = {}
    p = block_start + 8
    end = cd_off - 24
    while p < end:
        ln = struct.unpack_from("<Q", d, p)[0]
        pid = struct.unpack_from("<I", d, p + 8)[0]
        vals = d[p + 12:p + 8 + ln]
        pairs.setdefault(pid, []).append(vals)
        p += 8 + ln
    return pairs

def lp(buf, off):
    n = struct.unpack_from("<I", buf, off)[0]
    return buf[off + 4:off + 4 + n], off + 4 + n

def v2_certs(val):
    # v2 value: length-prefixed sequence of signers
    signers, _ = lp(val, 0)
    out, off = [], 0
    while off < len(signers):
        signer, off = lp(signers, off)
        signed_data, o = lp(signer, 0)      # signed data
        _sigs, o = lp(signer, o)            # signatures
        _pk, o = lp(signer, o)              # public key
        _digests, o2 = lp(signed_data, 0)   # digests
        certs, _ = lp(signed_data, o2)      # certificates
        c, co = [], 0
        while co < len(certs):
            der, co = lp(certs, co)
            c.append(der)
        out.append(c)
    return out

def describe(der, idx, outdir):
    fn = os.path.join(outdir, "apk_cert%d.der" % idx)
    with open(fn, "wb") as f:
        f.write(der)
    sha256 = hashlib.sha256(der).digest()
    md5 = hashlib.md5(der).digest()
    info = {
        "file": fn,
        "sha256_b64": base64.b64encode(sha256).decode(),
        "sha256_hex": sha256.hex().upper(),
        "md5_hex": md5.hex().upper().replace("0X", ""),
    }
    try:
        from cryptography import x509
        cert = x509.load_der_x509_certificate(der)
        info["subject"] = cert.subject.rfc4514_string()
        info["issuer"] = cert.issuer.rfc4514_string()
        info["serial"] = hex(cert.serial_number)
        info["nb"] = str(cert.not_valid_before_utc)
        info["na"] = str(cert.not_valid_after_utc)
        pk = cert.public_key()
        info["key"] = "%s %s" % (type(pk).__name__, getattr(pk, "key_size", ""))
        # 指纹按 scheme v2 的习惯，用完整证书 DER 的 sha256
        blob = (info["subject"] + info["issuer"]).upper()
        info["debug_like"] = ("CN=ANDROID DEBUG" in blob) or cert.serial_number == 1
    except ImportError:
        info["debug_like"] = None
        info["note"] = "未安装 cryptography，仅导出 DER：openssl x509 -in %s -inform der -noout -text" % fn
    return info

def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__ or "usage: apk_sigblock.py target.apk [outdir]")
    apk = sys.argv[1]
    outdir = sys.argv[2] if len(sys.argv) > 2 else "."
    os.makedirs(outdir, exist_ok=True)
    d = open(apk, "rb").read()
    print("[*] size=%d sha256=%s" % (len(d), hashlib.sha256(d).hexdigest()))
    eocd, cd_off, cd_size = find_eocd(d)
    print("[*] EOCD@%d central_dir@%d size=%d" % (eocd, cd_off, cd_size))
    pairs = parse_signing_block(d, cd_off)
    print("[*] signing block pairs: %s" % ", ".join("0x%08x(%dB)" % (k, len(v[0])) for k, v in pairs.items()))
    if not pairs:
        print("[!] 无签名对：APK 未签名或仅有 v1(JAR) 签名（看 META-INF/*.SF）")
    idx = 0
    for pid, name in ((V2_ID, "v2"), (V3_ID, "v3"), (V31_ID, "v3.1")):
        for val in pairs.get(pid, []):
            try:
                for certs in v2_certs(val):
                    for der in certs:
                        idx += 1
                        print("\n[+] %s signer cert #%d" % (name, idx))
                        for k, v in describe(der, idx, outdir).items():
                            print("    %-11s %s" % (k, v))
            except Exception as e:
                print("[!] %s 解析失败: %r" % (name, e))
    if idx == 0:
        print("[!] 未从 v2/v3 取到证书")

if __name__ == "__main__":
    main()
```