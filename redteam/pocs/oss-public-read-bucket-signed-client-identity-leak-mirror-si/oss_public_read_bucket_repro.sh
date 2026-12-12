# 仿站 SPA → 后端 OSS 桶 public-read 匿名读取（实证复现）

## 0. 结论与判据
- ListObjects 403  **不等于**  桶私有。必须用「随机 key 的 GetObject」做对象级分叉：
  - 404 NoSuchKey  ⇒ GetObject 放行（桶 ACL=public-read）
  - 403 + bucket acl ⇒ 对象级也私有
- 真实对象 = HEAD 200/206 + content-length + `x-oss-object-type: Normal` + ETag + `x-oss-hash-crc64ecma`，
  再用 Range 0-1023 核对魔数。SPA 回落 200（正文是 HTML）不算泄露。

## 1. 从 SPA bundle 找桶域名
```bash
BASE='https://<target>/<path>/'
curl -sS --noproxy '*' "$BASE" | grep -oE '(src|href)="[^"]+\.js"' | sort -u
# 对每个 bundle：
curl -sS --noproxy '*' 'https://<target>/<path>/assets/<bundle>.js' \
  | grep -oE 'https?://[a-zA-Z0-9._~:/-]+' | sort -u
# 重点关键词：BASE_IMG_URL baseURL apiHost uploadUrl oss cdn oss-<region> aliyuncs
# 另看 /down/ 下载页、热更新 .wgt 的绝对 URL —— 与图片常同桶
```

## 2. 三请求定性
```bash
B='https://<bucket>'

# 2.1 列举（预计 403，看错误体语义）
curl -sS --noproxy '*' "$B/?list-type=2&max-keys=5" | head -c 400
#  <Code>AccessDenied</Code> + <EC>0003-xxxx</EC>  => 桶存在，禁列
#  <Code>NoSuchBucket</Code>                        => 桶名/区域错
#  <ListBucketResult>                               => 可列举，直接枚举 <Key>

# 2.2 阴性对照（决定性）
curl -sS --noproxy '*' -o /dev/null -w '%{http_code}\n' \
  "$B/storage/default/20990101/nonexistent.png"
#  404 NoSuchKey => 放行；403 bucket acl => 私有，收手

# 2.3 真对象取证
curl -sS --noproxy '*' -I "$B/down/<file>.wgt"
curl -sS --noproxy '*' -r 0-1023 -o /tmp/h.bin -D /tmp/h.hdr "$B/down/<file>.wgt"
xxd -l 8 /tmp/h.bin
```

实测回显（脱敏后结构）：
```
GET /?list-type=2&max-keys=5        -> 403 <Code>AccessDenied</Code> <EC>0003-00000905</EC>
HEAD /down/<client>.wgt             -> 200 content-length: 22054059
                                       content-type: application/widget
                                       x-oss-object-type: Normal
                                       x-oss-hash-crc64ecma: <crc64>
                                       etag: "<32hex>"
                                       last-modified: <date>
GET /storage/default/20990101/nonexistent.png -> 404 <Code>NoSuchKey</Code> <EC>0026-00000001</EC>
```

## 3. 安装包 → 签名身份（IPA 例）
```bash
curl -sS --noproxy '*' -o c.ipa "$B/down/<client>_<ver>.ipa"
sha256sum c.ipa
unzip -o c.ipa 'Payload/*.app/embedded.mobileprovision' -d x
python3 - <<'EOF'
import plistlib,re
d=open([__import__('glob').glob('x/Payload/*.app/embedded.mobileprovision')][0][0],'rb').read()
p=re.search(rb'<\?xml.*?</plist>',d,re.S).group(0)
pl=plistlib.loads(p)
print(pl.get('AppIDName'), pl.get('TeamIdentifier'), pl.get('TeamName'))
print([c.hex() for c in pl.get('DeveloperCertificates',[])][:1])   # 证书 DER，自行 sha256
print(len(pl.get('ProvisionedDevices') or []),'devices')            # ad-hoc 设备 UDID 列表
EOF
```
读点：
- `TeamName` / `TeamIdentifier` → 真实（个人/公司）开发者主体，可与 App Store 侧身份关联；
- `DeveloperCertificates` → Apple Distribution 证书，算 SHA256 作指纹；
- `ProvisionedDevices` → ad-hoc 设备 UDID 清单；
- 每版本重签时证书/Team 会变，需按版本留存做时间线。

APK 侧同理：`apksigner verify --print-certs` / `keytool -printcert -jarfile`，读 v1/v2/v3 签名主体；
WGT（uni-app/H5 热更新包）解包含 `manifest.json`、业务接口与可能硬编码 key。

## 4. 同桶轮换 + 用户上传共命名空间
```bash
# 同一对象换一个自定义域，比 ETag/crc64/大小
curl -sS --noproxy '*' -I "$B/down/<same file>"        > a.h
curl -sS --noproxy '*' -I 'https://<bucket2>/down/<same file>' > b.h
diff <(grep -iE 'etag|content-length|x-oss-hash-crc64' a.h) \
     <(grep -iE 'etag|content-length|x-oss-hash-crc64' b.h)
# 完全一致 ⇒ 两个域名绑同一后端桶（同账号），可跨域轮换继续匿名提供
```
前端 `BASE_IMG_URL` 若指向该桶，则用户上传物与客户端物料共用命名空间：
```
<BASE_IMG_URL>/storage/default/<YYYYMMDD>/<rand>.<ext>
```
q-image-upload 之类组件把头像 / 收款二维码 / 证件(idcard) / 海报 直接以该前缀渲染。
桶不可列举，但 key 一旦从分享链接、日志、接口回显中泄露，任何人可匿名直读——
这是「信息泄露」升级为「用户隐私/证件数据泄露」的路径。

## 5. 失败排查
| 现象 | 原因 |
|---|---|
| SSL EOF / 返回代理页 | 没加 `--noproxy '*'` |
| 看到 ListObjects 403 就收手 | 误判，需做第 2.2 步 |
| 随机 key 回 200 | SPA/静态托管回落页，看 Content-Type 与正文 |
| 真实 key 全 404 | key 猜错；OSS 无目录语义，必须从前端/接口取真实 key |
| HEAD 结果异常 | CF 缓存，改 GET + Range 复核 |
