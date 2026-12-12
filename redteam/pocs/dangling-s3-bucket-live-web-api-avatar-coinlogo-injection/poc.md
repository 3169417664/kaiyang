# 线上匿名接口下发的头像/币种图标引用悬空 S3 桶 → 第三方认领后向真实交易页注入图片

## 结论 / 适用面
交易所/白标前台的头像、币种图标、banner 等图片 URL 通常由**匿名业务 JSON 接口**下发，而不是写死在 HTML 里。
若这些 URL 指向的 S3 桶在 S3 全局命名空间已无人注册（NoSuchBucket），任何第三方都能用自己的 AWS 账号
创建同名桶、上传同名 key，使交易所**真实交易/跟单页面**的图片位按攻击者内容渲染
→ 仿冒公告、收款二维码钓鱼、品牌内容注入（仅图片位，无脚本执行）。

本质是「接口下发的引用」与「存储实体」脱节，不是桶 ACL 配错。
判定三件套（NoSuchBucket vs AccessDenied vs PermanentRedirect）与邮件模板/下载页变体一致，
本条补的是**从匿名业务接口批量摸出图片主机**的方法与**页面级实载证据**。

## 前置
- 零凭据。多数站点只校验一个静态版本头（本例 `version: 3.1.2`），缺它时边缘直接回 403 空体 → 误判"接口不可用"
- 只需出网 443；只读 GET，串行 ≥1s/req
- RoE：只证明「该桶名可被第三方认领」；**不要 CreateBucket / PutObject**（写操作，且会占用全局桶名）
- 执行机挂系统代理 / TUN 时一律 `curl --noproxy '*'`（python `trust_env=False` / `ProxyHandler({})`），
  否则响应体与状态码可能被中间层改写，判据全废

## 步骤

### 0) 从匿名接口批量取图片引用（关键：别只爬 HTML）
```bash
# 带单员/带单列表（头像）
curl -sS --noproxy '*' -H 'version: 3.1.2' \
  'https://<WWW>/futures/fapi/user/v1/public/copy-trade/leader-list-v2?limit=100&page=1' -o leaders.json

# 币种图标配置
curl -sS --noproxy '*' -H 'version: 3.1.2' \
  'https://<WWW>/pro/p/config/coins/logo' -o coins.json

# 递归抓所有 S3 主机并按出现次数排序；出现次数高 / 同一对象键重复出现 = 头号可疑
python3 - leaders.json coins.json <<'PY'
import re,sys,collections
pat=re.compile(r'https?://([a-z0-9.\-]+\.amazonaws\.com)')
for f in sys.argv[1:]:
    txt=open(f,encoding='utf-8',errors='ignore').read()
    c=collections.Counter(pat.findall(txt))
    print('==',f,'total',sum(c.values()))
    for h,n in c.most_common():
        print(f'  {n:5d}  {h}')
PY
```
把主机拆成 `<bucket>` 与 `<region|accelerate>`：首段是不含 `.s3` 的部分，其余是端点形式。
同一对象键被几十条记录共用是典型信号（头像默认图、缺省 logo）。

### 1) 单键一击（主判据看错误体，不看状态码）
```bash
curl -sS --noproxy '*' -D - "https://<BUCKET>.s3.<REGION>.amazonaws.com/<KEY>"
```
```http
HTTP/1.1 404 Not Found
Content-Type: application/xml
Server: AmazonS3

<Error><Code>NoSuchBucket</Code><Message>The specified bucket does not exist</Message>
<BucketName><BUCKET></BucketName><RequestId>...</RequestId></Error>
```

### 2) 区域 + 全局双打（决定「能否被第三方认领」）
```bash
curl -sS --noproxy '*' -D - "https://<BUCKET>.s3.<REGION>.amazonaws.com/"
curl -sS --noproxy '*' -D - "https://<BUCKET>.s3.<REGION>.amazonaws.com/?list-type=2"
curl -sS --noproxy '*' -D - "https://<BUCKET>.s3.amazonaws.com/"          # 全局端点
```
判读：
- 区域与全局均 `404 <Code>NoSuchBucket</Code>`，且**无** `301 PermanentRedirect` / `x-amz-bucket-region`
  ⇒ 该名字在任何 region 都未被占用，**可被第三方认领**
- 全局 `301 PermanentRedirect` + `x-amz-bucket-region: xx` ⇒ 桶仍在别处存在，**判死**
- `403 AccessDenied` / `AllAccessDisabled` ⇒ 桶存在但私有，**判死**
- `200 <ListBucketResult>` ⇒ 桶存在且可列，转「对象存储匿名读」打法
- `<Code>NoSuchKey</Code>` ⇒ 桶存在、键不存在，**判死**（不可认领整桶）

### 3) s3-accelerate 端点的特殊说明
被引用形如 `<bucket>.s3-accelerate.amazonaws.com` 时，悬空桶在该端点同样回 `404 NoSuchBucket`。
但**抢注后要从 accelerate 端点命中对象，必须给桶开启 Transfer Acceleration**；
因此 accelerate 结果只能作「桶不存在」的辅证，必须与区域/全局端点结论一致才可下判。

### 4) 阴性对照（必须做）
- 同一批主机里通常有存活桶：`https://<KNOWN_BUCKET>.s3.amazonaws.com/` → `403 AccessDenied`（存在但私有）
- 存活图片主机直接 GET 对象 → `200` + 真实图片字节
- 随机桶名 → `404 NoSuchBucket`（与目标桶同形）
三者合起来说明判定依赖「存在 vs 不存在」的二分，而不是「随便哪个名字都 404」。

### 5) 页面级证明：线上页面确实请求这些 URL
```python
# pip install playwright && playwright install chromium
from playwright.sync_api import sync_playwright
hits=[]
with sync_playwright() as p:
    b=p.chromium.launch(args=["--no-sandbox"])
    pg=b.new_page()
    pg.on("request", lambda r: hits.append(r.url) if "amazonaws.com" in r.url else None)
    pg.goto("https://<WWW>/zh/copy-trading/futures", wait_until="domcontentloaded")
    pg.wait_for_timeout(8000)
    pg.goto("https://<WWW>/spot/trade/btc_usdt", wait_until="domcontentloaded")
    pg.wait_for_timeout(8000)
    b.close()
print("\n".join(dict.fromkeys(hits)))
```
判据：输出中出现 `<bucket>.s3-accelerate.amazonaws.com/<object-key>` 即证明线上页面真实请求该悬空资源。
注意 `requestfailed: net::ERR_BLOCKED_BY_ORB` 是浏览器对跨源非图片 MIME 的拦截（当前表现为破图），
**不代表没发请求**；不要因为 `failed` 就判"页面没加载"。

## 影响与边界
- 认领同名桶 + 上传同名 key 后，页面无需任何改动即自动渲染攻击者内容
  → 真实交易/跟单页上的仿冒公告、收款二维码、品牌/客服素材注入
- 仅图片位，**无 JS 执行**（除非另有可控 Content-Type 的上传面，另立条目）
- 未认领时表现为破图：模板/资产已丢失仍被引用，本身是资产治理缺陷，可单独按低危报

## 常见假阴性 / 误判
- **只爬 HTML**：图片 URL 由 JSON 下发，HTML 里看不到，会漏掉全部悬空点
- 缺业务版本头（如 `version: 3.1.2`）→ 403 空体，误判接口下线
- 走代理未 `--noproxy '*'`：拿到中间层 200 / 改写体，结论反了
- 只打 accelerate 端点、不打区域/全局端点
- 把 `403 AccessDenied` 当成不存在；把 `404 NoSuchKey` 当成 NoSuchBucket
- CloudFront / CDN 前置域名会掩盖 NoSuchBucket，必须改打 S3 原生端点
- 把「图片裂了」直接等同于「桶不存在」：必须走第 2/4 步二分

## 实测样例（只读，脱敏）
```
GET leader-list-v2 (version: 3.1.2) → 200，58 条，33 条 avatar 同指
    https://skybit111.s3-accelerate.amazonaws.com/android/20250124-181157.png
GET coins/logo                      → 200，799 条，32 条 logo 指向 4 个悬空主机：
    vlink2common.s3-accelerate        22
    vlink2common.s3.ap-southeast-1     2
    dgakk.s3.ap-southeast-1            5
    vlink2file.s3.ap-southeast-1       3

GET https://skybit111.s3-accelerate.amazonaws.com/android/20250124-181157.png → 404 NoSuchBucket (319B)
GET https://s3.amazonaws.com/skybit111/           → 404 NoSuchBucket（无 301 / 无 x-amz-bucket-region）
GET https://skybit111.s3.us-east-1.amazonaws.com/ → 404 NoSuchBucket
其余三桶的区域端点 / accelerate 端点 / 全局端点 → 全部 404 NoSuchBucket

阴性对照：ekb25app.s3.amazonaws.com          → 403 AccessDenied（桶存在但私有）
          skybit-2 / icoins 图片主机          → 200 真实图片
Playwright /zh/copy-trading/futures  → GET https://skybit111.s3-accelerate.amazonaws.com/android/20250124-181157.png
                                       (requestfailed net::ERR_BLOCKED_BY_ORB，破图)
Playwright /spot/trade/btc_usdt      → GET https://vlink2common.s3-accelerate.amazonaws.com/coin/2025080105313196644000046.png
```

## 同一打法、不同引用面
- 事务性邮件模板内嵌 img 悬空 → 邮件品牌图片注入：kb `dangling-s3-bucket-in-email-template-brand-image-injection`
- 官网下载页 `<a href>` 直链悬空桶 → 恶意 APK 投递：kb `dangling-s3-bucket-claim-supply-chain-apk`
- 本条 = 同一判据在「匿名业务接口下发 + 前台真实页面渲染」上的变体