# GCS 桶 `<brand>_assets_wallet` 匿名 ListBucket + GetObject

## 一、结论速览

| 项 | 结果 |
|---|---|
| 入口 | `https://storage.googleapis.com/<brand>_assets_wallet?max-keys=1000` |
| 鉴权 | 无（零 Cookie / 零 Authorization / 零签名） |
| XML API | 200，`application/xml`，21879B，`IsTruncated=false`，86 个 `<Key>` |
| JSON API | 200，`items=86`，无 `nextPageToken`，合计 ≈2.4MB |
| 对象读 | `providers/dark/MTN.png` → 200 `image/png` 3257B |
| 写入 | 未测（只读原则）；桶级 metadata `storage/v1/b/<bucket>` → 401 |
| CORS | 响应无 `Access-Control-Allow-Origin`；`?cors` → 403（需 `storage.buckets.get`） |
| 内容 | `logo/` 与 `providers/{light,dark,darkBlue}/` 下的支付渠道 logo（SAFARICOM / MTN / AIRTEL / TELEBIRR / HALOTEL 等） |
| 敏感键 | `.env` / `.env.production` / `config.json` / `service-account.json` / `.git/config` / `package.json` / `index.html` / `app.js.map` 逐条 404 NoSuchKey |
| 定级 | low —— 静态资产清单枚举 + 各国支付通道构成泄露，非数据泄露 |

## 二、桶名是怎么找到的（本条的真正价值点）

桶名 `betika_assets_wallet` **不在任何公开子域/资产清单里**，且含下划线 —— GCS 不允许把带下划线的桶名 CNAME 成 `<bucket>.<domain>`，所以子域爆破永远扫不到它。唯一入口是读现役前端构建产物：

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36'
B=https://wallet.<brand>.com

# 1) 首页拿 buildId 与 chunk 清单
curl -sS -A "$UA" "$B/" -o wallet_index.html
grep -oE '/_next/static/chunks/[^"]+\.js' wallet_index.html | sort -u

# 2) 下载 deposit / index 等业务 chunk，grep 桶 URL
for f in $(grep -oE '/_next/static/chunks/pages/[^"]+\.js' wallet_index.html | sort -u); do
  curl -sS -A "$UA" "$B$f" | grep -oE 'storage\.googleapis\.com/[A-Za-z0-9_.-]+'
done | sort -u
```

实测命中（2026-11-12）：

```
GET /_next/static/chunks/pages/deposit-eef7037bd3e6bc99.js  → 200 / 8581B
  正文含： https://storage.googleapis.com/betika_assets_wallet/providers/${...}
GET /_next/static/chunks/pages/index-60aef529b5581db9.js    → 200 / 8099B
  正文含同一前缀
```

两个 chunk 互相印证 = 该桶是**线上构建的现役依赖**，不是历史残留；因此桶内渠道清单与线上实际可选的支付方式一致，这就是「泄露渠道构成」的成立依据。

## 三、复现步骤（编号对应判据）

### 1. 匿名 ListBucket（XML API）

```bash
curl -sS --noproxy '*' -D xml_hdr.txt -o xml_full.xml \
  -w 'XMLFULL=%{http_code} SIZE=%{size_download}\n' \
  'https://storage.googleapis.com/betika_assets_wallet?max-keys=1000'
```

实测回显：

```
XMLFULL=200 SIZE=21879

<?xml version='1.0' encoding='UTF-8'?>
<ListBucketResult xmlns='http://doc.s3.amazonaws.com/2006-03-01'>
  <Name>betika_assets_wallet</Name>
  <Prefix></Prefix><Marker></Marker><MaxKeys>1000</MaxKeys>
  <IsTruncated>false</IsTruncated>
  <Contents><Key>logo/</Key>...</Contents>
  <Contents><Key>providers/dark/MTN.png</Key><Generation>1756878739310821</Generation><Size>3257</Size></Contents>
  ...
```

```bash
grep -o '<Key>' xml_full.xml | wc -l      # → 86
grep -o '<IsTruncated>[^<]*' xml_full.xml # → <IsTruncated>false
```

### 2. JSON API 交叉确认（排除单引擎误差）

```bash
curl -sS 'https://storage.googleapis.com/storage/v1/b/betika_assets_wallet/o?maxResults=1000' -o items.json
python3 - <<'PY'
import json
d = json.load(open('items.json'))
print('kind  =', d.get('kind'))
print('items =', len(d.get('items', [])))
print('next  =', d.get('nextPageToken'))
print('bytes =', sum(int(i.get('size', 0)) for i in d.get('items', [])))
PY
```

实测：`kind=storage#objects`、`items=86`、`next=None`、`bytes≈2.4MB`（无分页即全量）。

### 3. 对象级匿名 GetObject

```bash
curl -sS -o /dev/null -w '%{http_code} %{content_type} %{size_download}\n' \
  'https://storage.googleapis.com/betika_assets_wallet/providers/dark/MTN.png'
# → 200 image/png 3257
```

### 4. 阴性对照（两条都要做，否则结论不成立）

```bash
# a) 随机桶名
curl -sS -w ' [%{http_code}]\n' \
  'https://storage.googleapis.com/zzq9x7r4t2m8k1p6w3v5y0n2c4d6f8g1h9j7k5l3?max-keys=1'
# → HTTP/2 404  <Error><Code>NoSuchBucket</Code>

# b) 存在桶 + 不存在键
curl -sS 'https://storage.googleapis.com/betika_assets_wallet/providers/dark/ZZZ-not-exist.png' | head -c 120
# → <?xml version='1.0' encoding='UTF-8'?><Error><Code>NoSuchKey</Code>...
#   <Details>No such object: betika_assets_wallet/providers/dark/ZZZ-not-exist.png</D...
```

阳性对照（同族其它桶仍开着，佐证判定方法本身没问题）：

```bash
curl -sS -o /dev/null -w '%{http_code}\n' 'https://storage.googleapis.com/betika-staging-cdn?max-keys=1'  # → 200
```

### 5. 影响面收缩的四个边界

```bash
# 桶级 metadata（cors/lifecycle/iam 读不到）
curl -sS -o /dev/null -w 'bucketMeta=%{http_code}\n' 'https://storage.googleapis.com/storage/v1/b/betika_assets_wallet'   # → 401

# 跨源读取：无 ACAO
curl -sS -D - -o /dev/null -H 'Origin: https://evil.example' \
  'https://storage.googleapis.com/betika_assets_wallet/providers/dark/MTN.png' | grep -i 'access-control'   # → 空

# ?cors 子资源 403（需 storage.buckets.get）
curl -sS -o /dev/null -w 'cors=%{http_code}\n' 'https://storage.googleapis.com/betika_assets_wallet?cors'   # → 403

# 敏感键逐条探（全部 404 才算 low）
for k in .env .env.production config.json service-account.json .git/config package.json index.html app.js.map; do
  printf '%-24s %s\n' "$k" \
    "$(curl -sS -o /dev/null -w '%{http_code}' "https://storage.googleapis.com/betika_assets_wallet/$k")"
done
# → 8/8 均为 404（NoSuchKey）
```

## 四、对象键构成（86 个）

```
logo/                                   ← 目录占位键
providers/light/<PROVIDER>.png
providers/dark/<PROVIDER>.png
providers/darkBlue/<PROVIDER>.png
```

渠道覆盖：肯尼亚（SAFARICOM / AIRTEL / MPESA 系）、乌干达/加纳（MTN）、坦桑尼亚（TIGO/AIRTEL）、埃塞俄比亚（TELEBIRR）、索马里（HALOTEL）等。三套色系对应前端主题切换（light / dark / darkBlue），说明是 UI 素材而非业务数据。

## 五、为什么是 low 而不是更高

- 无凭据、无源码、无用户数据、无报表、无备份；8 个典型敏感键全 404。
- 桶属性不可读（401）、无 CORS（不能跨源读取，需先拿到对象 URL 才行）。
- 实际危害只有两条：① 86 个对象键是一份现成的字典，可用于后续对同族其它桶猜敏感路径；② 渠道清单本身暴露该国市场的支付通道构成（可辅助选择钓鱼/社工的收款渠道叙事）。
- 定级升档条件：一旦在同类桶里探到 `*.js.map` / `config*.json` / 结算报表 / 用户导出 → medium~high，参考同族 `betika-africa-cdn`（high）。

## 六、失败排查清单

| 现象 | 原因 / 处置 |
|---|---|
| 200 但返回 HTML 首页 | 打的是站点不是桶，或被代理/SPA 兜底；加 `--noproxy '*'` 直连 `storage.googleapis.com/<bucket>` |
| 200 但无 `<ListBucketResult>` | 中间缓存层改写了 XML；换 XML API 直连主机名再试 |
| 全部 403 `AccessDenied` | 该桶 list 已关闭；转「已知键匿名直读」路线 |
| 连随机桶名都 200 | 出口有透明代理/WAF 兜底，结论作废，换出口/换协议重测 |
| 子域爆破扫不到桶 | 桶名含 `_` 不能 CNAME 直挂；只能从构建产物/sourcemap/APK 里 grep |
| `IsTruncated=true` | 用末页 `<NextMarker>` 作 `&marker=` 翻页，直到 false 再定性 |

## 七、只读原则

全程只发 GET；未见写入面，未做 PUT/DELETE 探针（如需判定可写性，用随机键 PUT 后立即 DELETE 回滚，并先确认桶策略允许）。