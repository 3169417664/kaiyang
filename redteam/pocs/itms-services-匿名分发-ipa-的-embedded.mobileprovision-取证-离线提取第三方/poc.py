# itms-services 分发 IPA 的签名身份取证

## 前置
- 目标 App 走企业分发：`itms-services://?action=download-manifest&url=https://<host>/<x>.plist`
- 清单与 IPA 落在对象存储（实测形态：`Server: AliyunOSS`，对象级匿名读开、ListBucket 常关）
- 本地：python3（zipfile/plistlib）、openssl 3.x、≥2× 包体磁盘

## 步骤

### 1) 取 manifest
```bash
curl -sk --noproxy '*' -o app.plist 'https://<OSS_HOST>/<path>/<x>.plist'
python3 - <<'EOF'
import plistlib,json
d=plistlib.load(open('app.plist','rb'))
it=d['items'][0]
print(json.dumps(it['metadata'],ensure_ascii=False,indent=1))
for a in it['assets']:
    print(a['kind'], a['url'])
EOF
```
判据：`200` + metadata 含 `bundle-identifier`/`title`，`software-package` 指向 `.ipa`。
未见 `software-package` 说明该 plist 不是分发清单（可能是别的 udid 注册清单）。

### 2) 下 IPA（先 HEAD）
```bash
curl -sk --noproxy '*' -I 'https://<OSS_HOST>/<path>/<x>.ipa' | head -8
curl -sk --noproxy '*' -C - -o app.ipa 'https://<OSS_HOST>/<path>/<x>.ipa'
```
判据：`200` + `Content-Length` 与对象存储头（`x-oss-request-id` / `Server: AliyunOSS`）。

### 3) 解包取证
```bash
python3 ipa_prov_audit.py app.ipa
```

`ipa_prov_audit.py`：
```python
#!/usr/bin/env python3
"""从公开可分发的 IPA 离线提取企业签名身份 / 分发范围 / 权限清单。
用法: python3 ipa_prov_audit.py <app.ipa> [Payload/<X>.app]
产出: devcert_N.der（公钥证书）、prov_audit.json、判据打印
只读：不安装、不重签、不发起任何应用请求。
"""
import zipfile, plistlib, sys, json, os, hashlib, subprocess

KEYS = ['Name', 'AppIDName', 'TeamName', 'TeamIdentifier', 'ApplicationIdentifierPrefix',
        'CreationDate', 'ExpirationDate', 'ProvisionsAllDevices', 'ProvisionedDevices',
        'UUID', 'Platform', 'IsXcodeManaged']


def parse_provision(raw: bytes) -> dict:
    """mobileprovision = CMS(PKCS7) 外壳 + 内嵌 XML plist，必须先切片再解析。"""
    i, j = raw.find(b'<?xml'), raw.rfind(b'</plist>')
    if i < 0 or j < 0:
        raise ValueError('CMS 内未找到 XML plist 段（可能不是 mobileprovision）')
    return plistlib.loads(raw[i:j + len(b'</plist>')])


def main(ipa: str, app_name: str | None = None) -> int:
    z = zipfile.ZipFile(ipa)
    names = z.namelist()
    provs = [n for n in names if n.endswith('.app/embedded.mobileprovision')]
    if not provs:
        print('[!] 包内无 embedded.mobileprovision：未签名或已被剥离，改查 _CodeSignature/CodeResources')
        return 1
    if app_name:
        provs = [n for n in provs if n.startswith(f'Payload/{app_name}/')] or provs
    for n in provs:
        print(f'[*] {n}')
    prov_path = provs[0]
    pl = parse_provision(z.read(prov_path))

    info = {k: pl.get(k) for k in KEYS if pl.get(k) is not None}
    ent = pl.get('Entitlements', {}) or {}
    info['Entitlements'] = ent
    info['DeveloperCertificateCount'] = len(pl.get('DeveloperCertificates', []))
    json.dump(info, open('prov_audit.json', 'w'), ensure_ascii=False, indent=1, default=str)
    print(json.dumps(info, ensure_ascii=False, indent=1, default=str))

    team = (pl.get('TeamIdentifier') or ['?'])[0]
    appid = ent.get('application-identifier', '')
    print('\n=== 判据 ===')
    print('企业内签/不限 UDID:', pl.get('ProvisionsAllDevices') is True and not pl.get('ProvisionedDevices'))
    print('AppID 前缀 == TeamID:', appid.startswith(team + '.'), '|', appid)
    print('通配 associated-domains:', ent.get('com.apple.developer.associated-domains') in ('*', '*.', '*.*'))
    print('通配 keychain 组:', [g for g in ent.get('keychain-access-groups', []) if g.endswith('.*')])
    print('调试态 get-task-allow:', ent.get('get-task-allow'))

    for idx, der in enumerate(pl.get('DeveloperCertificates', [])):
        fn = f'devcert_{idx}.der'
        open(fn, 'wb').write(der)
        print(f'\n--- {fn} bytes={len(der)} sha256={hashlib.sha256(der).hexdigest()}')
        try:
            out = subprocess.run(['openssl', 'x509', '-inform', 'DER', '-in', fn, '-noout',
                                  '-subject', '-issuer', '-dates'],
                                 capture_output=True, text=True).stdout
            print(out.strip())
        except FileNotFoundError:
            print('(无 openssl：证书已落盘，稍后本机复核)')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else 'app.ipa',
                  sys.argv[2] if len(sys.argv) > 2 else None))
```

### 4) 实测结论（同一形态样本）
| 字段 | 值 |
|---|---|
| Name / AppIDName | Staff App / XC com esdlife staffapp |
| TeamName / TeamIdentifier | ESD Services Limited / 358KK8G5SM |
| ProvisionsAllDevices | true（且无 ProvisionedDevices）→ 企业内签、不限 UDID |
| 有效期 | CreationDate 2026-05-13 → ExpirationDate 2027-05-13 |
| application-identifier | 358KK8G5SM.com.esdlife.staffapp（与马甲包 bundle-id `com.<rand>.<rand>` 毫无关系） |
| com.apple.developer.associated-domains | `*`（通配关联域） |
| keychain-access-groups | `358KK8G5SM.*`、`com.apple.token` |
| aps-environment / get-task-allow | production / false |
| 证书 subject | UID=358KK8G5SM, CN=iPhone Distribution: ESD Services Limited, OU=358KK8G5SM, O=ESD Services Limited, C=US |
| 证书 issuer | Apple Worldwide Developer Relations CA, OU=G3 |
| 证书有效期 | 2025-05-19 → 2028-05-18 |
| DeveloperCertificates | 1 张，纯公钥 DER（无私钥/p12） |

判读：
- App ID 前缀、OU、TeamName 全部指向同一第三方企业身份，而 App 是马甲包 → **第三方企业签名身份被复用/借用分发**，证书持有人承担签名滥用（被下架、撤销连带）风险；
- `associated-domains='*'` 意味着该壳在自身 App ID 下可配置任意域做 universal link 认领（钓鱼落地/接管域名跳转的前置能力）；
- 只有公钥证书 → **不能**据此重签分发、也拿不到推送/钥匙串私钥；不要把本条夸大成"伪造签名直取密码面"。

## 失败时的常见原因
1. `mobileprovision` 直接 `plistlib.load` 报 `InvalidFileException` —— 忘了它是 CMS 外壳，必须先切 `<?xml`…`</plist>`。
2. plist 200、IPA 403/404 —— 对象级 ACL 与清单不一致，回下载页找真链或换同目录命名。
3. 包内无 `embedded.mobileprovision` —— 未签名/被重打包，改看 `Payload/*.app/_CodeSignature/CodeResources` 里的签名标识。
4. 解析出多个 `.app`（主包 + Frameworks/AppExtensions 的 `.appex`）—— 逐个看，主包取 `CFBundleExecutable` 命名那个。
5. 下载中断 —— `curl -C -` 续传；70MB 级包要留出 ≥2× 磁盘。