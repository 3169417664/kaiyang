# S3 桶 ListBucket 403 但 GetObject 200：用 asset-manifest.json 把不可列举桶变成可枚举

来源：task#242 / finding_id=3275（confirmed，low；vuln_class=info-expose → info-leak）
实例：https://duelbits.com（桶名即域名，`s3.amazonaws.com/duelbits.com`，region us-east-1）
方法论基线：kb#504（ListBucket 拒绝 / GetObject 放行的判定矩阵）

## 1. 原理
桶关了公共列举（ListBucket 403），但对象级 ACL 仍允许匿名读（GetObject 200）。直接 `/` 列举不通，
可从前端发布的 `asset-manifest.json`（或 `manifest.json` / `asset-manifest.txt` / `precache-manifest.*`）
拿到**全部对象键清单**，再逐个直取 —— 把"不可列举"降级为"可枚举"。

## 2. 前置条件
- 目标是 S3（或 S3 兼容）静态站桶，前端为 CRA/Vite/Webpack 构建（通常带 asset-manifest.json）。
- 零凭据；必须 `curl --noproxy '*'` 直连（代理会让 200 变 403/502）。

## 3. 三发定性
```bash
B='https://s3.amazonaws.com/duelbits.com'

# ① 列举被拒（但要有 bucket 存在的证据：403 AccessDenied 而非 NoSuchBucket）
curl -sS --noproxy '*' -D - -o body.xml "$B/?list-type=2&max-keys=1" | head -20
grep -oE '<Code>[^<]+</Code>' body.xml; grep -i 'x-amz-bucket-region' hdr.txt
# 命中：403 <Code>AccessDenied</Code> + x-amz-bucket-region: us-east-1

# ② 已知键直取成功（证明对象级匿名可读）
curl -sS --noproxy '*' -o idx.html -w 'index %{http_code} %{size_download}\n' "$B/index.html"
# 命中：200 / 12329B，响应带 x-amz-id-2 / x-amz-request-id（真 S3，不是 CDN 伪造）

# ③ 清单文件 → 全量键
curl -sS --noproxy '*' -o am.json -w 'manifest %{http_code} %{size_download}\n' "$B/asset-manifest.json"
python3 -c "
import json;d=json.load(open('am.json'))
f=d.get('files',{});print('entries',len(f));
print(list(f.items())[:5])"
# 命中：200 / 78776B，files 字典 980 个键
```

## 4. 判据汇总（三条）
1. `ListBucket` → **403 `AccessDenied`**（且 `x-amz-bucket-region` 存在 ⇒ 桶存在、不是 NoSuchBucket）；
2. `GET /index.html` → **200** 且响应带 `x-amz-id-2`/`x-amz-request-id`（直出 S3，对象级匿名可读）；
3. `GET /asset-manifest.json` → **200**，`files` 字典数百~数千键（可枚举性成立）。

阴性对照：
- `GET /<随机键>` → **403**（不是 200 兜底）；
- `POST /` → **405 MethodNotAllowed**（请求确实透传到 S3）。

## 5. 失败时的常见原因
| 现象 | 原因 / 处理 |
|---|---|
| 403 + `NoSuchBucket` | 桶名不对；从页面资源 URL 里取真实桶名/自定义域 |
| ListBucket 200 | 该桶本来就可列举 → 直接用 kb#1007 的做法，不需要本条 |
| 所有键都 403 | 对象级也私有 → 本条不成立，收手 |
| 200 但 body 是 CloudFront 错误页 | 打的是 CDN 域；换 `s3.amazonaws.com/<bucket>` 直连 |
| 000 / 502 | 没加 `--noproxy '*'` |
| manifest 404 | 不是 CRA 构建；试 `/manifest.json`、`/asset-manifest.txt`、`/precache-manifest.*.js`、`/build-manifest.json` |

## 6. 影响与边界（如实）
- 成立：桶的**对象清单**（980 键）与对象**内容**对匿名者开放，前端构建产物/配置/可能的内部文件可被完整取走。
- 边界：不能列举未知键（除 manifest 覆盖的部分）、未写入/删除、未发现凭证类文件（本条未做全量内容审计）。
  若 manifest 只含静态资源，价值定 low；若后续在其中找到配置/密钥，需另立条目升级。