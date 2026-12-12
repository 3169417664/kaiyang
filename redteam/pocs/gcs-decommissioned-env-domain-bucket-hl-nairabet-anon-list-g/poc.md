# 停用环境遗留域名型 GCS 桶匿名 list+get（hl.<brand>.com 实例）

## 摘要
域名型 GCS 桶（bucket 名 = 完整 host，如 `hl.<brand>.com`）的 `allUsers storage.objects.list/get`
在业务环境整体下线后**没有被回收**。前台 host 与全部 `*-api-hl.<brand>.com` 后端主机已 NXDOMAIN，
但桶本身仍匿名开放：

- `GET https://storage.googleapis.com/hl.<brand>.com/?max-keys=3` → 200 `application/xml`，`<ListBucketResult>`
- 全量 marker 翻页 → **1032 个对象**，顶层 `delimiter=/` 只有 `desktop/`、`mobile/` 两套构建
- `GetObject` 同开：`desktop/index.html`（1748B）、`desktop/main.<hash>.esm.js`（~493KB）均可零凭据直读
- bundle 内嵌运行期配置 `ENVIRONMENT_DATA`：`"version":"9.5.1"`、`"countryCode":"NG"`、
  `"brand":"<brand>"`、`"group":"g3"`、`users-api-hl.<brand>.com/v2` 等 API 基址

价值定位：**DNS 失效 ≠ 资产失效**。停用环境的桶通常保留最后一个可用构建，
比现役站更容易暴露内部包名、后端拓扑、国家/品牌映射与版本号；且无任何告警与访问日志牵动业务。

## 前置条件
- 零 Cookie / 零 Authorization / 零签名，全程只读 GET（不要 PUT/DELETE 探写）。
- 能访问 `storage.googleapis.com:443`；本机有系统代理时一律 `--noproxy '*'`
  （mitm 会改写/截断 XML 与 content-length，直接污染判定）。
- 桶名 = 疑似静态子域的完整 host。来源：被动枚举（subfinder / crt.sh / certspotter /
  subdomain.center / hackertarget）、现役 SPA 主 bundle 里的 API/资源 host 列表、
  其它公司桶的 `sitemap-index.xml`。

## 步骤

### 1) 一发定性（path-style，绕开前台 CF 规则）
```bash
curl -s --noproxy '*' -D - 'https://storage.googleapis.com/hl.<brand>.com/?max-keys=3'
```
期望：
```http
HTTP/2 200
content-type: application/xml

<?xml version='1.0' encoding='UTF-8'?>
<ListBucketResult xmlns='http://doc.s3.amazonaws.com/2006-03-01'>
  <Name>hl.<brand>.com</Name><Prefix></Prefix><Marker></Marker>
  <IsTruncated>true</IsTruncated>
  <Contents><Key>desktop/.babelrc</Key>…
```
> 注意：域名型前台 `https://hl.<brand>.com/` 可能被 Cloudflare 按主机规则统一 403，
> 那只说明 WAF 挡了 host 入口，不说明桶关闭 —— 必须换 `storage.googleapis.com/<host>/` path-style 再判。

### 2) 顶层结构
```bash
curl -s --noproxy '*' 'https://storage.googleapis.com/hl.<brand>.com/?delimiter=/&max-keys=1000'
```
判据：`CommonPrefixes` 仅 `desktop/`、`mobile/`，`IsTruncated=false`
→ 单品牌单国家、两套前端构建，可直接按 `desktop/`、`mobile/` 分别全量拉取。

### 3) 全量翻页（XML v1 语义）
`max-keys=1000` + 上一页 `NextMarker` 作为 `marker` 参数，直到 `IsTruncated=false`。
不要用 `?list-type=2` 判定该族桶（v1/v2 行为不同，容易误判为关闭）。
```python
# 骨架：解析 <Key> 与 <NextMarker>，循环即可；本例共 1032 个对象
```

### 4) list+get 同开抽样（证明可用键直读）
```bash
curl -s --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' \
  'https://storage.googleapis.com/hl.<brand>.com/desktop/index.html'
# 200 1748

# 主 bundle 名带构建 hash，键只能从 list 结果取，不能猜
curl -s --noproxy '*' 'https://storage.googleapis.com/hl.<brand>.com/desktop/main.<hash>.esm.js' \
  | grep -oE '"(version|countryCode|brand|group)":"[^"]*"'
# 200 ~493KB text/javascript；"version":"9.5.1" "countryCode":"NG" "brand":"<brand>" "group":"g3"
```

### 5) 证明环境已停用（把"配置错误"升级为"遗留未清理"）
```bash
curl -s -H 'accept: application/dns-json' \
  'https://cloudflare-dns.com/dns-query?name=hl.<brand>.com&type=A'
# {"Status":3, ... Authority <brand>.com cloudflare NS}   → NXDOMAIN

# 桶内 bundle 里出现的每台后端主机逐一解析
for h in sports-api-hl.<brand>.com live-publisher-api-hl.<brand>.com users-api-hl.<brand>.com \
         bets-api-hl.<brand>.com gaming-api-hl.<brand>.com bet-builder-api-hl.<brand>.com ; do
  getent hosts "$h" || echo "$h NXDOMAIN"
done
```
6/6 均 `Errno -2 Name or service not known` → 整套环境已下线，桶属遗留资产而非现役分发面。

### 6) 阴性对照（必做）
```bash
curl -s --noproxy '*' -o - -w '\n%{http_code}\n' \
  'https://storage.googleapis.com/zzq-nonexist-9f3a-77/?max-keys=1'
# 404 <Error><Code>NoSuchBucket</Code>

curl -s --noproxy '*' -o - -w '\n%{http_code}\n' \
  'https://storage.googleapis.com/hl.<brand>.com/__no_such_key__.js'
# 404 <Code>NoSuchKey</Code>
```
两个报错语义正常 → 排除"任意桶名都回 200"的 catch-all 假象。

## 判据表
| 观察 | 判定 |
|---|---|
| 200 + `application/xml` + `<ListBucketResult>` + `<Name>` 与请求 host 一致 | 匿名 ListBucket 成立 |
| `<IsTruncated>true` 且 marker 能翻页到 `false` | 桶非空、可穷尽枚举（本例 1032） |
| 键为 `desktop/*.esm.js`、`desktop/index.html`、`package.json`、`project.json`、`states/`、`languages` | 真实前端构建产物，非占位桶 |
| 前台 host A 记录 `{"Status":3}` + 全部 `*-api-hl` 主机 getaddrinfo 失败 | 环境已停用，桶为遗留资产 |
| 随机桶 404 `NoSuchBucket`、同桶不存在键 404 `NoSuchKey` | 结果真实 |
| `AccessDenied`(list) 但已知键 GET 200 | list 关、read 开 → 改已知键直读 |
| 前台 403 且 path-style 也 403 | 桶关闭或 host 规则覆盖到 storage 侧，换其它姊妹域 |

## 常见失败原因
1. **只测前台域名入口**：CF 按主机规则统一 403，会误判"桶已关"。必须 path-style。
2. **走系统代理/抓包代理**：XML 被改写、体积与状态码被篡改 → 一律 `--noproxy '*'` 复测一次。
3. **靠猜对象键**：带 hash 的 `main.<hash>.esm.js` 无法猜，必须 list 后取；固定名
   （`index.html`、`package.json`、`project.json`、`.babelrc`）可直接拼。
4. **NXDOMAIN 就放弃**：DNS 失效是线索不是终点，bucket 名与 host 解耦，仍可 path-style 打。
5. **用 `list-type=2` 判死**：该族桶按 XML v1（`prefix`/`delimiter`/`marker`/`NextMarker`）。
6. **把 `?policy` 回显当桶策略**：GCS 会把它当列表参数回键列表。

## 复用姿势（同类目标）
1. 从历史子域清单里挑出**已 NXDOMAIN** 的静态类子域（`hl.` / `cdn.` / `static.` / `assets.` / `android-app.`）。
2. 每个都当域名型桶，path-style 打一发 `GET /?max-keys=3`。
3. 200 即列顶层 + 全量翻页；抽 `index.html` 与主 bundle，grep 版本号/品牌/国家/API 基址。
4. 用 DNS 侧（A 记录 + 后端主机逐一 getaddrinfo）证明环境停用，报告里按"遗留资产未清理"定性。
5. 桶内发现的 `*-api-hl` 主机名可再拿去反查是否有别的现役环境同名桶（同前缀跨品牌/国家繁殖）。

## 本轮边界
只读：list 全量 + 抽读 `index.html` / `main.<hash>.esm.js`，未下载全部 1032 对象，
未 PUT/DELETE，未对桶内其它文件做内容审计。