# iOS 生产包签名身份与代码完整性取证（第三方企业证书重签 + dylib 注入）

## 原理

iOS 免商店（itms-services / in-house）分发的链条上，用户最终装的是「分发商当时托管的那个 IPA」。
厂商在更新接口里只给了一个第三方 OTA 链接，包的签名与可执行代码完全由分发商决定。判断「厂商是否掌控制品」只需三件事：

1. `Payload/<App>.app/embedded.mobileprovision` 里的签名身份是谁；
2. 该身份下的 `Entitlements.application-identifier`（形如 `<TeamID>.<bundle id>`）是否与包内 `Info.plist` 的
   `CFBundleIdentifier` 一致；
3. 主二进制有没有被额外加载的 dylib（`@executable_path/...`、`@rpath/...`、`@loader_path/...`）。

三者合起来能定性：**生产包的签名身份与代码负载是否由厂商自己掌握**。

## 判据（三条同时成立才下结论）

| # | 判据 | 典型回显 |
|---|------|----------|
| a | 签名身份与产品主体无关，且 `application-identifier` 的 bundle 段 ≠ `CFBundleIdentifier` | `TeamIdentifier=<第三方TeamID>`、`application-identifier=<第三方TeamID>.com.cd-rail.zhct` vs 包内 `com.xpay.xpayUserApp` |
| b | 企业 in-house 描述文件，任意设备可装 | `ProvisionsAllDevices=True`（App Store 包甚至没有 embedded.mobileprovision） |
| c | 主二进制有额外注入 dylib，且 dylib 内含分发商水印 | `@executable_path/VqpN4aCtav.dylib`；dylib 里 `<app>@<数字>@<TeamID>@<appid>` |

**降级/否证条件（很重要）**：
- 企业自有证书 + `application-identifier` 后缀 == `CFBundleIdentifier` → 正常 in-house 分发，不成立；
- 只有描述文件元数据、没有 dylib 注入 → 只能算签名身份信息暴露（见 kb `itms-services-匿名分发-ipa-的-embedded.mobileprovision-取证-离线提取第三方`）；
- 拿不到「制品/元数据可写」的证据 → 只能写「完整性/供应链风险」，不能写「攻击者可替换安装包」。本类定级参考 medium。

## 复现步骤

### 0) 先把生产 IPA 匿名取回（这段是既有弹药，别重写）

见 kb 条目 `app-dist-spa-inhouse-plist-osskey-unauth-ipa-download-chain`：
`getinfo?appid=` → `inhouse?appid=&k=` → `/mapi/plist?cmduuid=` → `/clientapi/app/ipa?osskey=`。

```bash
curl -sS --noproxy '*' 'https://<app-host>/api/v1/app/version?platform=ios'   # 取 iosUrl / appid
curl -sSL --noproxy '*' -o app.ipa 'https://<dist-host>/clientapi/app/ipa?osskey=<32hex>'
sha256sum app.ipa && file app.ipa
```

### 1) 一键取证脚本

```bash
python3 ipa_signing_integrity_audit.py app.ipa          # 加 --json 便于批量
```

### 2) 期望输出形态

```
[ipa] app.ipa  sha256=f961a561...
[app] bundle_id=com.<target>.app  executable=<Runner>
[profile] team=<第三方企业>  team_id=<第三方TeamID>  name=<profile名>
          application_identifier=<第三方TeamID>.<无关bundle>  provisions_all_devices=True
[judge] signing_identity_mismatch=True        # application-identifier 的 bundle 段 != CFBundleIdentifier
[dylib] @executable_path/<随机名>.dylib  in_bundle=True  watermark=<app>@<数字>@<TeamID>@<appid>
[verdict] 签名身份与代码负载不受厂商掌控（完整性风险，需另证可写方可升级）
```

### 3) macOS 补充（可选）

```bash
unzip -o app.ipa 'Payload/*' -d pkg/
codesign -dvvv pkg/Payload/*.app 2>&1 | head -20
codesign -d --entitlements :- pkg/Payload/*.app 2>/dev/null
```

### 4) 证书池佐证（只读）

同一分发站常另挂 `jump.mobileprovision` 供游客分发用，解析它往往得到**第二张**无关企业证书
（不同 TeamID、不同 application-identifier、同样 `ProvisionsAllDevices=True`），说明这是超级签/企业证书池，
不是为某个客户单独签的。

### 5) 制品存储的阴性对照（决定定级）

把对象存储签名 URL 里的签名参数去掉再直读：

```bash
curl -sS --noproxy '*' -o /dev/null -w '%{http_code}\n' 'https://<oss-host>/private/ipa/signed/<md5>.ipa'
# 403 = 私有桶，只能证明「匿名可取 + 签名身份非自有」，不能证明可覆盖/可投毒
```

## 一键脚本（本地用合成 IPA 冒烟通过）

```python
#!/usr/bin/env python3
# ipa_signing_integrity_audit.py <app.ipa> [--json]
# 判据见正文；只读本地文件，不发任何网络请求。
import hashlib, json, plistlib, re, sys, zipfile

DYLIB_REF = re.compile(rb'@(?:executable_path|rpath|loader_path)/[A-Za-z0-9_.\-/]{3,}')
WATERMARK = re.compile(rb'[A-Za-z0-9_.\-]{2,}@\d{3,}@[A-Z0-9]{10}@[a-z0-9]{4,}')


def load_profile(blob):
    """embedded.mobileprovision 是 CMS/PKCS#7 包裹，取出其中 XML plist 段。"""
    i, j = blob.find(b'<?xml'), blob.find(b'</plist>')
    if i >= 0 and j > i:
        return plistlib.loads(blob[i:j + len(b'</plist>')])
    raise SystemExit('[-] 未找到 XML plist 段（可能是 DER 未剥离：macOS 用 security cms -D -i）')


def main(path, as_json):
    out = {'ipa': path}
    z = zipfile.ZipFile(path)
    names = z.namelist()
    info_name = next((n for n in names
                      if re.match(r'^Payload/[^/]+\.app/Info\.plist$', n)), None)
    if not info_name:
        raise SystemExit('[-] 不是标准 IPA 结构（缺 Payload/*.app/Info.plist）')
    base = info_name[:-len('Info.plist')]
    info = plistlib.loads(z.read(info_name))
    out['bundle_id'] = info.get('CFBundleIdentifier')
    out['executable'] = info.get('CFBundleExecutable')

    prof_name = next((n for n in names if n == base + 'embedded.mobileprovision'), None)
    if not prof_name:
        out['profile'] = None
        out['judge'] = {'provisions_all_devices': False,
                        'signing_identity_mismatch': False,
                        'note': 'no embedded.mobileprovision（App Store 包常见）'}
    else:
        prof = load_profile(z.read(prof_name))
        ent = prof.get('Entitlements') or {}
        appid = ent.get('application-identifier') or prof.get('application-identifier')
        team = prof.get('TeamIdentifier') or []
        team = team[0] if isinstance(team, list) and team else team
        suffix = appid.split('.', 1)[1] if appid and '.' in appid else None
        out['profile'] = {
            'name': prof.get('Name'), 'team_name': prof.get('TeamName'),
            'team_id': team, 'application_identifier': appid,
            'provisions_all_devices': bool(prof.get('ProvisionsAllDevices')),
            'expiration': str(prof.get('ExpirationDate')),
        }
        out['judge'] = {
            'provisions_all_devices': bool(prof.get('ProvisionsAllDevices')),
            'signing_identity_mismatch': bool(suffix and suffix != out['bundle_id']),
            'appid_suffix': suffix,
        }

    exe = base + (out['executable'] or '')
    refs = []
    if out['executable'] and exe in names:
        binblob = z.read(exe)
        refs = sorted({r.decode() for r in DYLIB_REF.findall(binblob)})
    out['dylib_refs'] = refs

    out['dylibs'] = []
    for ref in refs:
        leaf = ref.rsplit('/', 1)[-1]
        cand = next((n for n in names if n.endswith('/' + leaf)), None)
        entry = {'ref': ref, 'found_in_bundle': bool(cand)}
        if cand:
            blob = z.read(cand)
            m = WATERMARK.search(blob)
            entry['watermark'] = m.group().decode(errors='replace') if m else None
        out['dylibs'].append(entry)

    out['sha256'] = hashlib.sha256(open(path, 'rb').read()).hexdigest()

    if as_json:
        print(json.dumps(out, ensure_ascii=False, indent=2))
        return
    p = out['profile'] or {}
    print(f"[ipa] {path}  sha256={out['sha256']}")
    print(f"[app] bundle_id={out['bundle_id']}  executable={out['executable']}")
    print(f"[profile] team={p.get('team_name')}  team_id={p.get('team_id')}  name={p.get('name')}")
    print(f"          application_identifier={p.get('application_identifier')}  "
          f"provisions_all_devices={p.get('provisions_all_devices')}")
    print(f"[judge] signing_identity_mismatch={out['judge']['signing_identity_mismatch']}")
    for d in out['dylibs']:
        print(f"[dylib] {d['ref']}  in_bundle={d['found_in_bundle']}  watermark={d.get('watermark')}")
    ok = (out['judge'].get('signing_identity_mismatch')
          and out['judge'].get('provisions_all_devices')
          and any(d['ref'].startswith('@executable_path') or d['ref'].startswith('@rpath')
                  for d in out['dylibs']))
    print('[verdict] ' + ('签名身份与代码负载不受厂商掌控（完整性风险，需另证可写方可升级）'
                          if ok else '三条判据未全部成立，不能下此结论'))


if __name__ == '__main__':
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    if not args:
        raise SystemExit('usage: ipa_signing_integrity_audit.py <app.ipa> [--json]')
    main(args[0], '--json' in sys.argv)
```

## 常见失败与误判

- **plistlib 直接读 mobileprovision 报错**：它是 CMS/PKCS#7 容器。Linux 上截 `<?xml`…`</plist>`，
  macOS 用 `security cms -D -i embedded.mobileprovision`，openssl 用 `smime -verify -noverify -inform der`。
- **只看到 TeamName 陌生就判「被黑」**：过度结论。判据是 `application-identifier` 与 `CFBundleIdentifier`
  的关系 + dylib 注入 + ProvisionsAllDevices，三者缺一不可。
- **只 grep dylib 名**：注入也可能走 `@rpath/`、`@loader_path/` 或 LC_LOAD_WEAK_DYLIB，三种前缀都要扫；
  最终确认用 `otool -L`（macOS）。
- **代理污染**：取包阶段走平台 mitm 会得到假 200/假 403，`--noproxy '*'`，比对 sha256 与 Content-Length。
- **打主站域名取包**：plist/ipa 常在不同分发主机上，一律用响应体里给出的 host。
- **把「重签」直接写成「可投毒」**：需先证明 OSS/元数据可写；私有桶直读 403 就是阴性对照，必须写进报告。
- **脱敏**：第三方企业名、TeamID、无关 bundle id、无关分发/存储域名一律替换为占位符，只留判据形态。

## 实测实例（task#34 / finding 823）

`app.xpayb.com` 的 iOS 更新接口匿名给出 `iosUrl` → 分发 SaaS 四环零鉴权 → 40,576,945B 生产 IPA
（sha256 `f961a561…`，Server: AliyunOSS）→ 描述文件 `TeamName=<第三方企业>`、`TeamIdentifier=A9HAF6NT6S`、
`application-identifier=A9HAF6NT6S.com.<无关bundle>`、`ProvisionsAllDevices=True`，而包内
`CFBundleIdentifier=com.<目标bundle>`；主二进制加载 `@executable_path/<随机名>.dylib`，dylib 内水印
`<app>@<数字>@A9HAF6NT6S@<appid>`。同站另一 `jump.mobileprovision` 为第二家无关企业证书（`ZN438TT4S3`），
证明是企业证书池/超级签。去掉签名参数直读对象 key → 403，故定级 medium（完整性/供应链），不升级为「可篡改」。

## 关联

- 取包原语（同一台分发主机、四环无鉴权）：`app-dist-spa-inhouse-plist-osskey-unauth-ipa-download-chain`
- 分发 SaaS 元数据面（getinfo/webclip/appid 枚举）：`app-dist-spa-clientapi-getinfo-webclip-unauth-appid-enum`
- 只有描述文件元数据、无 dylib 判据的轻量取证：`itms-services-匿名分发-ipa-的-embedded.mobileprovision-取证-离线提取第三方`
- 同任务 Android 侧的同类问题（调试证书签名）：`apk-production-signed-with-android-debug-cert-update-trust-a`