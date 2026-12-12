# 从公开可读的 IPA 判定「官方 App 被第三方企业证书重签」

> 同桶的枚举/清单获取见 `s3-listbucket-mobile-distribution-bucket-internal-dir-ota-ma`（id 650）与
> `s3-bucket-anonymous-listbucket-full-inventory-admin-export-a`（id 585）。本条只解决一件事：
> **拿到 IPA 后，怎么在不整包下载的前提下证明签名身份不对**。

## 一、适用面与前置

- 目标有移动端分发桶/目录，安装包匿名可读（`HEAD` 200 + `Accept-Ranges: bytes`）。
- 分发形态是 OTA（`itms-services://`）或官网直链，通常不是 App Store 包 —— 这正是企业证书重签的高发场景。
- 不需要 Apple 开发者账号、不需要 macOS、不需要 codesign 工具；纯 HTTP + Python 标准库即可。
- 注意：App Store 包（加密/FairPlay）同样可用本方法读 profile 与 CodeDirectory，但签名主体应为 Apple 分发证书，判据不同。

## 二、核心思路：只读 zip 的两处

IPA 是 zip。整包可能有上百 MB，但判定只需要两段：

1. **文件尾部 128KB** —— 找 EOCD（`PK\x05\x06`），得到中央目录偏移/大小/条目数；
2. **中央目录 + 两个条目** ——
   - `Payload/<App>.app/embedded.mobileprovision`（几百字节到几十 KB）
   - `Payload/<App>.app/<CFBundleExecutable>`（Mach-O，含代码签名 Blob；若包大，先看中央目录里的压缩大小，必要时再分段取）

每次都用 `Range: bytes=a-b`，HTTP 层就是普通 GET，服务端日志里也只是一次范围读。

## 三、脚本 A：Range 读 zip 中央目录并抽条目（rangezip.py）

```python
#!/usr/bin/env python3
"""Range-based zip inspector: 只读 EOCD/中央目录 + 指定条目，适用于远程 IPA/APK。"""
import sys, struct, zlib, requests

URL = sys.argv[1]
UA  = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
S = requests.Session(); S.headers.update({"User-Agent": UA})

def get_range(a, b):
    r = S.get(URL, headers={"Range": f"bytes={a}-{b}"}, timeout=90)
    r.raise_for_status()
    return r.content

h = S.head(URL, timeout=60)
size = int(h.headers["content-length"])
print("SIZE", size, "accept-ranges", h.headers.get("accept-ranges"),
      "ct", h.headers.get("content-type"))

tail_len = min(size, 128 * 1024)
tail = get_range(size - tail_len, size - 1)
pos = tail.rfind(b"PK\x05\x06")
if pos < 0:
    sys.exit("no EOCD in tail; enlarge tail window")
_, disk, cd_disk, n_this, n_total, cd_size, cd_off, clen = struct.unpack("<IHHHHIIH", tail[pos:pos+22])
print(f"EOCD n_total={n_total} cd_size={cd_size} cd_off={cd_off} comment_len={clen}")

cd = get_range(cd_off, cd_off + cd_size - 1)
ents = []; p = 0
while p + 46 <= len(cd) and cd[p:p+4] == b"PK\x01\x02":
    (ver, verneed, flags, method, mtime, mdate, crc, csize, usize, fnlen, extralen,
     cmtlen, dstart, iattr, eattr, lho) = struct.unpack("<HHHHHHIIIHHHHHII", cd[p+4:p+46])
    name = cd[p+46:p+46+fnlen].decode("utf-8", "replace")
    ents.append((name, method, csize, usize, lho))
    p += 46 + fnlen + extralen + cmtlen
print("entries parsed:", len(ents))
for t in [e for e in ents if "mobileprovision" in e[0].lower()]:
    print("  profile entry:", t)

def extract(name):
    for (nm, method, csize, usize, lho) in ents:
        if nm != name:
            continue
        lh = get_range(lho, lho + 29)
        if lh[:4] != b"PK\x03\x04":
            raise SystemExit("bad local header for " + name)
        fnlen, extralen = struct.unpack("<HH", lh[26:30])
        start = lho + 30 + fnlen + extralen
        data = get_range(start, start + csize - 1)
        return data if method == 0 else zlib.decompress(data, -15)
    raise SystemExit("not found: " + name)

for name in [e[0] for e in ents if e[0].lower().endswith("embedded.mobileprovision")]:
    d = extract(name)
    open("embedded.mobileprovision", "wb").write(d)
    i = d.find(b"<?xml"); j = d.find(b"</plist>")
    print("profile bytes", len(d), "plist slice", (i, j + 8))
    if i >= 0 and j > i:
        open("embedded.mobileprovision.plist", "wb").write(d[i:j+8])
    break

for cand in [e[0] for e in ents if e[0].endswith(".app/Info.plist")]:
    d = extract(cand)
    open("Info.plist", "wb").write(d)
    print("Info.plist ->", cand, len(d))
    break
```

跑法：

```bash
python3 rangezip.py "https://<s3-endpoint>/app/<App>_latest.ipa"
```

## 四、脚本 B：打印签名身份关键字段（ipa_profile.py）

```python
#!/usr/bin/env python3
"""Range-extract embedded.mobileprovision and print the identity fields that matter."""
import sys, struct, zlib, time, plistlib, json, requests

URL = sys.argv[1]
S = requests.Session(); S.headers.update({"User-Agent": "Mozilla/5.0"})

def rng(a, b, tries=5):
    last = None
    for i in range(tries):
        try:
            r = S.get(URL, headers={"Range": f"bytes={a}-{b}"}, timeout=180)
            r.raise_for_status(); return r.content
        except Exception as ex:
            last = ex; time.sleep(2 + i * 2)
    raise last

size = int(S.head(URL, timeout=60).headers["content-length"])
tl = min(size, 128 * 1024)
tail = rng(size - tl, size - 1)
p = tail.rfind(b"PK\x05\x06")
if p < 0: sys.exit("NO_EOCD")
_, _, _, _, nt, cds, cdo, cl = struct.unpack("<IHHHHIIH", tail[p:p+22])
cd = rng(cdo, cdo + cds - 1); q = 0; ents = {}
while q + 46 <= len(cd) and cd[q:q+4] == b"PK\x01\x02":
    f = struct.unpack("<HHHHHHIIIHHHHHII", cd[q+4:q+46])
    fn, ex, cm = f[9], f[10], f[11]
    ents[cd[q+46:q+46+fn].decode("utf-8", "replace")] = (f[3], f[7], f[8], f[15])
    q += 46 + fn + ex + cm

tgt = [k for k in ents if k.lower().endswith("embedded.mobileprovision")]
print("entries", len(ents), "target", tgt)
mth, csz, usz, lho = ents[tgt[0]]
lh = rng(lho, lho + 29); fl, el = struct.unpack("<HH", lh[26:30]); st = lho + 30 + fl + el
d = rng(st, st + csz - 1); d = d if mth == 0 else zlib.decompress(d, -15)
i = d.find(b"<?xml"); j = d.find(b"</plist>")
pr = plistlib.loads(d[i:j+8])

for k in ["AppIDName", "Name", "TeamName", "TeamIdentifier", "ApplicationIdentifierPrefix",
          "CreationDate", "ExpirationDate", "ProvisionsAllDevices", "ProvisionedDevices"]:
    if k in pr:
        v = pr[k]
        if k == "ProvisionedDevices": v = f"{len(v)} devices"
        print(k, "=", json.dumps(v, default=str)[:400])
print("Entitlements =", json.dumps(pr.get("Entitlements", {}), default=str)[:800])

# 签名证书主体：profile 内嵌 DER
open("devcert_0.cer", "wb").write(pr["DeveloperCertificates"][0])
# openssl x509 -inform DER -in devcert_0.cer -noout -subject -dates
```

## 五、脚本 C：解析 Mach-O 代码签名（codesign_inspect.py）

profile 只是「允许装」，真正生效的签名在 Mach-O 的 `LC_CODE_SIGNATURE`。两者不一致时**以 CodeDirectory/CMS 为准**。

```python
#!/usr/bin/env python3
"""Parse iOS Mach-O code signature: CodeDirectory identifier/teamID, entitlements, CMS certs."""
import struct, sys, subprocess, plistlib, json, zlib, time, requests

IPA = sys.argv[1]; EXE = sys.argv[2]        # e.g. Payload/App.app/App
S = requests.Session(); S.headers.update({"User-Agent": "Mozilla/5.0"})

def rng(a, b, tries=5):
    last = None
    for i in range(tries):
        try:
            r = S.get(IPA, headers={"Range": f"bytes={a}-{b}"}, timeout=180)
            r.raise_for_status(); return r.content
        except Exception as ex:
            last = ex; time.sleep(3 + i * 2)
    raise last

size = int(S.head(IPA, timeout=60).headers["content-length"])
tl = min(size, 128 * 1024); tail = rng(size - tl, size - 1)
p = tail.rfind(b"PK\x05\x06")
_, _, _, _, nt, cds, cdo, cl = struct.unpack("<IHHHHIIH", tail[p:p+22])
cd = rng(cdo, cdo + cds - 1); q = 0; ents = {}
while q + 46 <= len(cd) and cd[q:q+4] == b"PK\x01\x02":
    f = struct.unpack("<HHHHHHIIIHHHHHII", cd[q+4:q+46])
    fn, ex, cm = f[9], f[10], f[11]
    ents[cd[q+46:q+46+fn].decode("utf-8", "replace")] = (f[3], f[7], f[8], f[15])
    q += 46 + fn + ex + cm

def extract(name):
    mth, csz, usz, lho = ents[name]
    lh = rng(lho, lho + 29); fl, el = struct.unpack("<HH", lh[26:30]); st = lho + 30 + fl + el
    print("fetching", name, "compressed", csz, "->", usz)
    d = rng(st, st + csz - 1)
    return d if mth == 0 else zlib.decompress(d, -15)

exe = extract(EXE)
magic = struct.unpack("<I", exe[:4])[0]
if magic in (0xFEEDFACF, 0xFEEDFACE):
    base = 0
elif struct.unpack(">I", exe[:4])[0] == 0xCAFEBABE:          # FAT / universal
    nfat = struct.unpack(">I", exe[4:8])[0]; best = (0, 0)
    for i in range(nfat):
        cp, cs, off, sz, al = struct.unpack(">IIIII", exe[8+i*20:8+i*20+20])
        if sz > best[1]: best = (off, sz)
    base = best[0]
else:
    sys.exit("unknown Mach-O magic")

ncmds, sizeofcmds = struct.unpack("<II", exe[base+16:base+24])
off = base + 32; cs = None
for i in range(ncmds):
    cmd, cmdsz = struct.unpack("<II", exe[off:off+8])
    if cmd == 0x1d:                                          # LC_CODE_SIGNATURE
        cs = struct.unpack("<II", exe[off+8:off+16]); break
    off += cmdsz
dataoff, datasize = cs
blob = exe[dataoff:dataoff+datasize]
open("codesig.blob", "wb").write(blob)

mag, length, count = struct.unpack(">III", blob[:12])
print("SuperBlob", hex(mag), "len", length, "count", count)
idx = {}
for i in range(count):
    t, o = struct.unpack(">II", blob[12+i*8:20+i*8]); idx[t] = o
print("types", {hex(k): v for k, v in idx.items()})

def cstr(b, o):
    e = b.find(b"\x00", o); return b[o:e].decode("utf-8", "replace")

if 0 in idx:                                                # CodeDirectory
    o = idx[0]
    m, ln, ver, flags, hashOff, identOff, nSpec, nCode, codeLimit, hashSize, hashType, platform, pageSize, spare2 = \
        struct.unpack(">IIIIIIIIIBBBBI", blob[o:o+44])
    print("CD ver", hex(ver), "identifier:", cstr(blob, o+identOff),
          "nCode", nCode, "codeLimit", codeLimit, "hashType", hashType)
    if ver >= 0x20200:
        teamOff = struct.unpack(">I", blob[o+48:o+52])[0]
        print("teamID:", cstr(blob, o+teamOff) if teamOff else "(none)")

if 5 in idx:                                                # Entitlements
    o = idx[5]; m, ln = struct.unpack(">II", blob[o:o+8]); entb = blob[o+8:o+ln]
    open("codesig_entitlements.plist", "wb").write(entb)
    print("ENTITLEMENTS:", json.dumps(plistlib.loads(entb), indent=1, default=str)[:1500])

if 0x10000 in idx:                                          # CMS signature
    o = idx[0x10000]; m, ln = struct.unpack(">II", blob[o:o+8]); cms = blob[o+8:o+ln]
    open("codesig_cms.der", "wb").write(cms)
    r = subprocess.run(["openssl", "pkcs7", "-inform", "DER", "-in", "codesig_cms.der",
                        "-print_certs", "-noout"], capture_output=True, text=True)
    print(r.stdout[:1200])
```

```bash
python3 codesign_inspect.py "https://<s3-endpoint>/app/<App>_latest.ipa" "Payload/<App>.app/<App>"
```

## 六、实测判据模板（本次命中的形态）

| 来源 | 字段 | 正常应满足 | 实测异常 |
|---|---|---|---|
| Info.plist | CFBundleIdentifier | 厂商自有 bundle id | `com.bitradex.exchange.p1` |
| mobileprovision | AppIDName / Name | 厂商 App 名 | `dopamine` / `dopamineim` |
| mobileprovision | TeamName / TeamIdentifier | 厂商自有 team | 第三方企业 `<TeamName>` / `78RB2HPLBA` |
| mobileprovision | application-identifier | `<team>.<bundle-id>` | `78RB2HPLBA.com.dopamine.cn` |
| mobileprovision | ProvisionsAllDevices | false（App Store） | **true**（企业 in-house） |
| CodeDirectory | identifier / teamID | 与 Info.plist 对应 | `com.bitradex.exchange.p1` / `78RB2HPLBA` |
| Entitlements | application-identifier | 同上一致 | `78RB2HPLBA.com.dopamine.cn` |
| Entitlements | 权限面 | 业务所需 | 额外授予 `com.apple.developer.healthkit` + `healthkit.access=[health-records]` |
| CMS | subject | 厂商分发证书 | `iPhone Distribution: <第三方企业>` |

**成立条件（至少两条互证）**：profile 的 teamID/app-id 与 Mach-O CodeDirectory 的 identifier/teamID 对不上；或签名主体与 App 归属方无关；或 ProvisionsAllDevices=true 且由非厂商 team 签发。

## 七、多版本对照（把「偶发」变成「链路」）

同一 App 的历史包应批量抽 profile（每个包仍是 Range 读，几秒钟一个），把
`版本 → TeamName / TeamIdentifier / AppIDName / application-identifier / 有效期` 列成表：

```
<ver A>  TeamName=<企业A>  Team=<TEAM-A>  AppIDName=<A 的业务>  app-id=<TEAM-A>.<A 的域名>   有效期 已过期
<ver B>  TeamName=<机构B>  Team=<TEAM-B>  AppIDName=<B 的业务>  app-id=<TEAM-B>.<B 的域名>
<Latest> TeamName=<企业C>  Team=<TEAM-C>  AppIDName=<C 的业务>  app-id=<TEAM-C>.<C 的域名>   有效期 未来
```

三个互不相关的 team 签同一个 App 的不同版本 ⇒ 不是「借用一次」，而是稳定的重打包/代签流水线。这一步是定级从 medium 拉到 high 的关键。

## 八、影响面与定级口径

**已证（可写进报告）**
- 官方 App 的代码完整性/信任锚点落在第三方企业证书上：证书持有者可签出同 AppIDName 的包；证书被吊销或过期会导致已安装用户无法重签、新安装失败。
- 企业证书被跨主体复用（银行/政府机构/其他企业的企业开发者凭证被用于一个交易所 App），是 Apple Enterprise Program 滥用的直接证据，暴露重打包供应链。
- 分发桶匿名可读，使这些第三方签名身份、team id 与 app-id 对全网公开，可被第三方仿冒方直接复用。
- 明文可核对的完整性缺口：OTA manifest 不含 IPA 哈希；备份 manifest 指向第三方对象存储上的同名 IPA（同一 Content-Length），说明存在第二分发源。

**未证（不得写成结论）**
- 桶可写/可替换 IPA：本次对 PUT / DELETE / POST?uploads / ?acl 全部 403（含 `Anonymous users cannot initiate multipart uploads`）⇒ 只读，投毒未成立。
- 第三方证书是否仍有效/是否已被 Apple 吊销：只读了 notBefore/notAfter，未做 OCSP/CRL 校验。
- 证书私钥是否泄露：无证据。

定级建议：签名信任锚点失控 + 跨主体证书复用 + 证据公开 ⇒ **high**（供应链完整性）。若同时桶可写或能拿到证书私钥，升 critical。

## 九、常见失败原因

1. **456 / 403 但浏览器能开** —— Cloudflare 对默认 UA；换浏览器 UA，或直连 `<bucket>.s3.<region>.amazonaws.com`（region 可从 301 的 `X-Amz-Bucket-Region` 得到）。
2. **找不到 EOCD** —— 只取了 128KB 但 EOCD 前有超长注释（上限 65557B），或服务端不支持 Range（`Accept-Ranges` 缺失）；先确认 HEAD 的 `accept-ranges: bytes`。
3. **解压报错** —— 条目 method=0（stored，未压缩）时不要 zlib 解；按中央目录第 4 个字段判断。
4. **没有 embedded.mobileprovision** —— 某些包用 `_CodeSignature/CodeResources` 而非内嵌 profile；或条目名大小写不同，先打印全部含 `mobileprovision` 的键。
5. **只解析 profile 就结案** —— profile 可能是旧版残留；必须以 Mach-O CodeDirectory + CMS 为准。
6. **universal 包取错切片** —— magic=0xcafebabe 时先按 fat_arch 选最大切片，否则 load command 解析全乱。
7. **健康/敏感 entitlement 缺失** —— 不同版本 entitlement 会变，只报当版实际存在的项，别跨版本拼。

## 十、纪律

- 只做 `HEAD` / `Range` 只读；不整包下载、不批量拉全部历史包（抽样 3–4 个版本足够证明链路）。
- 写面探针必须用无害、可识别的键名，且不覆盖任何既有对象；探针失败就明确写「只读」。
- 报告分栏：**已证 / 未证**；不要因为「签名不对」就跳到「可以被投毒」。
- 第三方实体名、team id 属证据，可保留；与本目标无关的资产域名/主机名一律泛化为 `<第三方对象存储>`。
