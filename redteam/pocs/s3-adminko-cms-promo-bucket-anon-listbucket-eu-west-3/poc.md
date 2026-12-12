# S3 桶匿名 ListBucket（ListBucketResult）判定与全量枚举

## 0) 前置
- 已知候选桶名与区域，来源优先级：
  1. 目标前端构建产物 / 主 bundle / HAR 里出现的 `https://<bucket>.s3.<region>.amazonaws.com/...`；
  2. 业务接口响应字段（本例：推广位接口的 `main_image` 字段直接带出 `.../promotions/<REGION>/<file>`）；
  3. `<brand>-<用途>` 命名的桶名置换（asset/media/static/promo/cdn）。
- 零 AK/SK、零 Cookie、零 Authorization、零签名（不是预签名 URL），全程只读 GET。
- 能直连 `*.s3.<region>.amazonaws.com:443`。本机有系统代理时先 `--noproxy '*'` 复测一次：mitm 代理会改写/截断 XML、改 Content-Length，导致把 200 误判成 403 或反过来。

## 1) 一发定性：匿名 ListBucket
```bash
B=https://adminko.s3.eu-west-3.amazonaws.com
curl -sS --noproxy '*' -A 'Mozilla/5.0' -D h_root.txt -o b_root.bin \
     -w 'code=%{http_code} bytes=%{size_download} type=%{content_type}\n' "$B/"
head -c 600 b_root.bin; echo
```

判定成立要同时满足：
- `code=200`；
- 响应头 `Server: AmazonS3`、`X-Amz-Bucket-Region: <region>`；
- `Content-Type: application/xml`；
- body 以 `<?xml ...?><ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">` 开头，含 `<Name><桶名></Name>`、`<MaxKeys>1000</MaxKeys>`。

## 2) 负对照（必做，排除 catch-all / 伪造 / 前端兜底页）
```bash
R="zz$(head -c8 /dev/urandom | od -An -tx1 | tr -d ' \n')-rand"
curl -sS --noproxy '*' -o b_rand.txt -w '%{http_code} %{size_download}\n' "$B/$R"
cat b_rand.txt
```
- 期望：`404` + `<Error><Code>NoSuchKey</Code><Message>The specified key does not exist.</Message>`。
- 若根路径也返回同样的 `NoSuchKey`/`AccessDenied`（403 + `<Code>AccessDenied</Code>`），则匿名 ListBucket 不成立，收手。
- 若根路径 200 但随机键返回一个 HTML 页面或 200 空体，说明前面挂的是 CDN/反代兜底，不是 S3 直出，结论不成立。

## 3) 分页全量枚举（ListObjectsV1 marker 方式）
```bash
python3 - <<'PY'
import urllib.request, xml.etree.ElementTree as ET, os, time
B="https://adminko.s3.eu-west-3.amazonaws.com/"
ns={"s":"http://s3.amazonaws.com/doc/2006-03-01/"}
marker=""; n=0; total=0
while True:
    u=B+"?marker="+urllib.parse.quote(marker) if marker else B+"/"
    req=urllib.request.Request(u, headers={"User-Agent":"Mozilla/5.0"})
    body=urllib.request.urlopen(req, timeout=30).read()
    r=ET.fromstring(body)
    keys=r.findall("s:Contents/s:Key", ns)
    for k in keys: print(k.text)
    n+=len(keys)
    total+=sum(int(x.text) for x in r.findall("s:Contents/s:Size", ns))
    tr=r.findtext("s:IsTruncated", default="false", namespaces=ns)
    if tr!="true" or not keys: break
    marker=keys[-1].text
    time.sleep(0.5)   # 控制速率，避免被 S3 限流
print("keys=",n,"bytes=",total, file=__import__("sys").stderr)
PY
```
- V1 用 `?marker=<上一页最后一个 Key>`；V2 用 `?list-type=2&start-after=<Key>`，两者等价。
- 加 `&delimiter=/` 可以先只看"目录"层，快速判断桶内结构（根级平铺 vs 分层）。
- 加 `&prefix=<业务前缀>` 定向看某棵子树（本例 `promotions/`）。

## 4) 结果判读（本例实测）
- 单页 200 + `IsTruncated=true` → 桶内对象远超 1000，需分页。
- 首屏 1000 个键全部为根级 `adminko<YYYY-MM-DD-HH-MM-SS>-<16hex>`（无扩展名），2019-06-05→06-07，322B~52,636B，合计 1,514,475B。
- 当页无 `.sql/.zip/.bak/.env/.config` 类扩展名 → 当前页不含配置/备份，风险落在"对象清单泄露 + 后续字典"层面。
- 无扩展名 + 纯时间戳命名 = 典型的 CMS 生成的素材/附件命名，往往是 `Content-Disposition: attachment` 下载，内容类型只能靠 GetObject 的 `Content-Type` 判。

## 5) 对象读取权限（与列表权限是两个独立开关，别混判）
列表放行 ≠ 对象可读。单独用 HEAD 打一个已知 Key：
```bash
k=$(python3 -c "import sys,xml.etree.ElementTree as ET;print(ET.parse('b_root.bin').getroot().find('{http://s3.amazonaws.com/doc/2006-03-01/}Contents/{http://s3.amazonaws.com/doc/2006-03-01/}Key').text)")
curl -sS -I --noproxy '*' "$B/$k"
```
- `200` + `Content-Length` → 匿名 GetObject 也开放，可直接取对象内容。
- `403` + `<Code>AccessDenied</Code>` → 只有 ListBucket，对象私有；到此为止，别再拿 Key 去猜敏感路径。
- `404 NoSuchKey` → 键不存在（例如被删/改名），不代表对象权限。

## 6) 常见失败原因
| 现象 | 原因 | 处理 |
|---|---|---|
| 403 + `<Code>AccessDenied</Code>` + `<Message>Access Denied</Message>` | 桶私有，或只在对象级授权 | 收手，别当漏洞 |
| 403 + `<Code>SignatureDoesNotMatch</Code>` | 走了某个 CDN 改写，或带了错误 Authorization 头 | 去掉所有认证头，加 `--noproxy '*'` 重打 |
| 404 `<Code>NoSuchBucket</Code>` | 桶名或区域写错（S3 全球命名空间，但区域端点必须匹配） | 用 `X-Amz-Bucket-Region` 或 `aws s3api get-bucket-location` 校正 |
| 301 `<Code>PermanentRedirect</Code>` + `Endpoint` | 区域不对 | 按响应里的 `Endpoint` 换区域重打 |
| 200 但返回 HTML | 前面挂的是 Cloudflare/反代兜底页 | 改成 `https://<bucket>.s3.<region>.amazonaws.com/` 或 `https://s3.<region>.amazonaws.com/<bucket>/` path-style |
| 200 但 `IsTruncated=false` 且 Contents 为空 | 桶合法但确实空，或匿名只有 prefix 级权限 | 加 `?prefix=` 探已知前缀 |
| 每页 1000 条分不完 | 未按 marker/start-after 翻页 | 按第 3 节脚本翻页 |

## 7) 局限与边界（写结论时必须写明）
- 本次仅证明 **ListBucket 匿名开放**；GetObject 是否放行**未实测**（按任务红线未取对象内容）。
- 报告里要把"列表权限"和"对象读取权限"分开写，不要把前者当成"素材/数据泄露"。
- 只读探针：不要 PUT/POST/DELETE，任何写操作都会污染结论并在桶日志留痕。

## 8) 同类差异备注
同产品另有一个桶 `<cdn 子域>.<品牌域>`（eu-central-1）同样匿名 ListBucket，但那个桶里放的是仿品牌登录页 + 预签名 POST 回传凭据（高），与本条"推广素材桶、仅对象名枚举"（中）是两个不同资产、不同利用点，结论不要互相套用。