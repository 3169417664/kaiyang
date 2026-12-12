# Betika 前端 webpack sourcemap 全量公开 → Vue 源码 / API 基址 / 内网域名导出（www 生产 + test 旧版镜像）+ assetlinks.json App 标识泄露

> 2026-11-12 合并回填：原名 finding_id=189（www 侧 .js.map + assetlinks.json，判 low），
> 与既有 finding_id=181/183（www 全量 chunk、test 旧版镜像，判 medium）同一利用点，故合入本条，不另立条目。

## 1. 结论

`https://<HOST>/<LOCALE>/assets/` 下所有 `.js.map` 匿名可下载，前端为 webpack 构建的 Vue SPA。
sourcemap v3 同时带 `sources`（文件路径树）与 `sourcesContent`（**原始源码逐行原文**），
所以不登录、不带 Cookie 就能还原整个前端工程，并从中直接读出：

- 全部后端 API 基址（含多市场/多环境）；
- 全部接口路径与请求参数（可据此构造 IDOR / 访问控制验证 / 参数 fuzz）；
- 常量与状态机枚举、路由表、feature flag；
- **内网命名空间域名**（`.int.` / `dev01` 之类），把外部暴露面延伸到内部服务名；
- 认证/token 处理逻辑（`src/utils/auth.js` 的 localStorage 读写、`src/store/index.js` 的 Vuex 模块）。

同站 `/.well-known/assetlinks.json` 未收敛，公开 Android 包名与签名证书指纹（Digital Asset Links 本是给 App Link 用的公开文件，
但把「App 包名 + 3 个 sha256_cert_fingerprints」一并交给匿名访问者，等于给出 App 侧资产标识与重打包对照指纹）。

本次两台主机实测产出（同类目标可直接对标）：

| 指标 | www（生产） | test（旧版生产镜像） |
|---|---|---|
| 入口 | `https://www.betika.com/en-ke/` | `https://test.betika.com/en-ke/`（200 / 5125B，`last-modified: Mon, 25 Nov 2024 14:04:36 GMT`，`etag: W/"674483f4-1405"`，`via: 1.1 google`） |
| 主包 | `app.d6ea3da32ad9be4b993d.js` | `app.0ddbade7ceddd23f28d9.js` → 1,302,209 字节，尾部 `//# sourceMappingURL=app.0ddbade7ceddd23f28d9.js.map` |
| 主包 map | 5,295,196 字节 application/json | 2,590,119 字节 application/octet-stream |
| 主包 sources | 650 个源文件 | 545 个源文件 |
| sourcesContent | 3,733,848 字符 | 1,831,491 字符 |
| chunk map | 108 条 id→hash 映射，逐个可下，去重合并 2447 个源文件 | 3.js.map 1,774,337B、10.js.map 4,914,503B、11.js.map 33,237B，合计约 9.3MB |
| 其它 map | vendor `*.js.map` 18,313B、`10.*.js.map` 5,127,174B 均 200 | — |
| 泄露基址 | `https://api.betika.com/v1/`、`https://api.betika.com/v2/`、`https://live.betika.com/v1/`、`https://ws.betika.com/api/` | 同源 config，`baseUrl` 指向 `api.betika.com` |
| 内网域名 | `https://dynamic-bet-share.dev01.int.betika.com` | — |
| 配置外泄 | `NO_INDEX_HOSTS=test.betika.com,ke.betika.com` | — |
| App 标识 | 见 §7：`com.app.betika.android` + 3 个 sha256 指纹 | — |

> test 侧的价值：它是 2024-11-25 的**旧版生产前端镜像**。与 www 当前构建做差分，能找出已下线但仍可能存活于后端的旧接口契约、旧参数名、旧枚举值。

## 2. 前置条件

- 目标是 webpack / vite / CRA 一类打包的 SPA，构建产物在 `/assets/`（或 `/static/js/`）下，文件名形如 `<name>.<hash>.js`。
- 构建时未关闭 sourcemap，且 CDN/WAF 未拦截 `*.js.map`。
- 匿名可达：不需要账号、Cookie、Token。
- **路径必须落在 `/<locale>/` 前缀下**（本例 `/en-ke/`）；其它路径被 Cloudflare WAF 规则直接 403。
- **必须带浏览器 UA**：Cloudflare 前置时默认 `curl/8.x` UA 容易吃到质询页（403 / challenge HTML），带 Chrome UA 即可直出 200；本环境实测未触发 JS 挑战。
- 本机配了系统代理时先直连验证（`--noproxy '*'`），代理改写会污染 JSON 判定。

## 3. 步骤

### 3.1 确认构建类型并拿主包哈希

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36'

curl -sk -H "User-Agent: $UA" https://<HOST>/<LOCALE>/ -o index.html
grep -oE '/assets/[A-Za-z0-9._-]+\.js' index.html | sort -u
```

典型回显：`/en-ke/assets/app.d6ea3da32ad9be4b993d.js` 等 5 个主包。
顺手看 HTML 内联常量，常有环境清单泄露：

```bash
grep -oE 'NO_INDEX_HOSTS=[^"<]*' index.html
# → NO_INDEX_HOSTS=test.betika.com,ke.betika.com
```

### 3.2 主判据：主包 map 是否公开

```bash
curl -sk -H "User-Agent: $UA" \
  -o app.js.map -w '%{http_code} %{size_download} %{content_type}\n' \
  https://<HOST>/<LOCALE>/assets/app.d6ea3da32ad9be4b993d.js.map
# → 200 5295196 application/json

python3 - <<'PY'
import json
d = json.load(open('app.js.map'))
print(d.get('version'), len(d['sources']), len(d.get('sourcesContent') or []))
print(d['sources'][:5])
PY
# → 3 650 650
# → ['webpack:///webpack/bootstrap', 'webpack:///./src/utils/env.js', ...]
```

三条同时成立才算源码级泄露：

1. HTTP 200，`content-type: application/json`（或 `application/octet-stream`，body 仍是 JSON）；
2. `version == 3`；
3. `sourcesContent` 存在，长度与 `sources` 对齐，元素是可读原文（`import ...` / `export default` / Vue SFC）。

只有 `sources` 没有 `sourcesContent` 时仍算中等泄露：文件路径树本身就是功能地图
（`src/api/xxx.js`、`src/views/xxx/index.vue`），能定位接口模块与页面归属。

单发 curl 判定串（可复制）：

```bash
curl -sS -o app.map -w '%{http_code}|%{size_download}|%{content_type}\n' \
  https://<HOST>/<LOCALE>/assets/app.<hash>.js.map
# 实测回显：200|5295196|application/json
head -c 120 app.map
# {"version":3,"sources":["webpack:///webpack/bootstrap",...
```

### 3.3 从 app.js 抽 chunk 表，遍历全部懒加载分片

只抓首页引用的几个主包会漏掉按路由懒加载的业务模块。chunk 的 id→hash 映射写在主包的运行时代码里，
形如 `{"3":"b14d121ae8e05822b352","4":"...","5":"..."}`：

```bash
curl -sk -H "User-Agent: $UA" https://<HOST>/<LOCALE>/assets/app.d6ea3da32ad9be4b993d.js -o app.js

python3 - <<'PY'
import re, json
s = open('app.js', encoding='utf-8', errors='ignore').read()
cands = re.findall(r'\{[^{}]*?"\d+"\s*:\s*"[0-9a-f]{16,}"[^{}]*?\}', s)
best = max(cands, key=lambda x: len(re.findall(r'"\d+"\s*:', x)), default=None)
m = dict(re.findall(r'"(\d+)"\s*:\s*"([0-9a-f]{16,})"', best)) if best else {}
json.dump(m, open('chunks.json', 'w'), indent=1)
print('chunks:', len(m), list(m.items())[:5])
PY
# → chunks: 108 {('3','b14d121ae8e05822b352'), ...}
```

先抽一个验证分片确实公开：

```bash
curl -sk -H "User-Agent: $UA" -o 3.js.map -w '%{http_code} %{size_download}\n' \
  https://<HOST>/<LOCALE>/assets/3.b14d121ae8e05822b352.js.map
# → 200 1805221
```

### 3.4 批量下载 + 全量还原源码

```bash
cat > export_maps.py <<'PY'
import json, os, time, urllib.request

BASE = "https://<HOST>"
PREFIX = "/en-ke/assets/"
UA = {"User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
                    "(KHTML, like Gecko) Chrome/120.0 Safari/537.36"}
op = urllib.request.build_opener(urllib.request.ProxyHandler({}))   # 绕过系统代理

def get(path):
    req = urllib.request.Request(BASE + path, headers=UA)
    with op.open(req, timeout=90) as r:
        return r.read(), r.headers.get("content-type", "")

chunks = json.load(open("chunks.json"))
paths = [f"{PREFIX}app.d6ea3da32ad9be4b993d.js.map"]
paths += [f"{PREFIX}{cid}.{h}.js.map" for cid, h in sorted(chunks.items())]

os.makedirs("mapsrc", exist_ok=True)
srcs, ok, fail = {}, 0, 0
for i, p in enumerate(paths, 1):
    try:
        b, ct = get(p)
    except Exception as e:
        print("ERR", p, e); fail += 1; continue
    if not b.lstrip().startswith(b"{"):
        print("NOT-JSON", p, len(b), ct, "(SPA fallback 或质询页)"); fail += 1; continue
    try:
        m = json.loads(b)
    except Exception:
        print("BAD-JSON", p); fail += 1; continue
    if m.get("version") != 3:
        print("NOT-V3", p); fail += 1; continue
    content = m.get("sourcesContent") or []
    for j, s in enumerate(m.get("sources", [])):
        if "node_modules" in s or s.startswith("webpack/"):
            continue
        srcs[s] = content[j] if j < len(content) and content[j] else ""
    ok += 1
    open("mapsrc/" + p.strip("/").replace("/", "_") + ".json", "wb").write(b)
    print(f"{i}/{len(paths)} {p} {len(b)} sources={len(m.get('sources', []))}")
    time.sleep(0.3)

json.dump(srcs, open("srcs.json", "w"), ensure_ascii=False)
print(f"ok={ok} fail={fail} 源文件={len(srcs)} 有正文={sum(1 for v in srcs.values() if v)}")
PY
python3 export_maps.py
# → ok=109 fail=0 源文件=2447 有正文=2447
```

test 侧同样流程，只是换 BASE 与 PREFIX（`https://test.betika.com` + `/en-ke/assets/`），
主包换成 `app.0ddbade7ceddd23f28d9.js.map`；单发核对命令：

```bash
curl -sk -H "User-Agent: $UA" -o test_app.js.map \
  -w '%{http_code} %{size_download} %{content_type}\n' \
  https://test.betika.com/en-ke/assets/app.0ddbade7ceddd23f28d9.js.map
# → 200 2590119 application/octet-stream
python3 -c "import json;d=json.load(open('test_app.js.map'));print(len(d['sources']), bool(d['sourcesContent']), sum(len(x or '') for x in d['sourcesContent']))"
# → 545 True 1831491
```

### 3.5 从还原源码里点名提资产（本条真正价值）

```bash
python3 - <<'PY'
import json, re
d = json.load(open("srcs.json"))
body = "\n".join(d.values())

print("== 文件清单（按目录聚合）==")
dirs = {}
for s in d:
    k = "/".join(s.split("/")[2:4]); dirs[k] = dirs.get(k, 0) + 1
for k, v in sorted(dirs.items(), key=lambda x: -x[1])[:20]:
    print(f"  {v:5d}  {k}")

print("== 后端基址 / 域名 ==")
for u in sorted(set(re.findall(r'https?://[A-Za-z0-9.\-:/{}]+', body))):
    print("  ", u)

print("== 配置文件命中 ==")
for pat in ("env.js", "config.js", "router/index.js", "utils/auth.js", "store/index.js"):
    for s in d:
        if s.endswith(pat):
            print(f"--- {s} ---"); print(d[s][:3000])

print("== 接口与参数 ==")
for e in sorted(set(re.findall(r'\$\{(?:BASE_URL|BASE_V2_URL|LIVE_URL)\}[A-Za-z0-9_\-/?=&${}.]*', body)))[:80]:
    print("  ", e)
PY
```

本次实测命中（原样保留，作为判据样例）：

```js
BASE_URL                      = 'https://api.betika.com/v1/'
BASE_V2_URL                   = 'https://api.betika.com/v2/'
LIVE_URL                      = 'https://live.betika.com/v1/'
NOTIFICATIONS_API_URL         = 'https://ws.betika.com/api/'
BET_SHARING_IMAGE_API_URL     = 'https://dynamic-bet-share.dev01.int.betika.com'
NO_INDEX_HOSTS                = 'test.betika.com,ke.betika.com'
```

```js
GET  ${BASE_URL}uo/matches
POST ${BASE_URL}mytransactions
GET  ${BASE_V2_URL}cashout/whitelist?profile_id=...
```

> 注意 `dev01.int.` 这一段：外部扫不到、但在 sourcemap 里明文写着，属于内部命名空间泄露，
> 优先交给资产测绘去解析（很可能只在内网/VPN 可达，可用来判断内网结构）。

### 3.6 test / www 差分（额外收益）

两套构建的 `src/api/*`、`src/router/index.js`、`src/config/config.js` 并排 diff：

```bash
python3 - <<'PY'
import json
a = json.load(open("srcs_test.json")); b = json.load(open("srcs_www.json"))
for k in sorted(set(b) - set(a)): print("www-only:", k)
for k in sorted(set(a) - set(b)): print("test-only:", k)
PY
```

test-only 的接口模块即「已从生产前端下线、但后端可能仍活着」的旧接口，优先拿去做非预期/参数 fuzz。

## 7. 配套：/.well-known/assetlinks.json 泄露 Android 包名与签名指纹

### 7.1 请求与实测回显

```bash
curl -sS -D - -o assetlinks.json -H 'User-Agent: Mozilla/5.0 ... Chrome/120.0' \
  https://<HOST>/.well-known/assetlinks.json
# HTTP/2 200
# content-type: application/json
python3 -m json.tool assetlinks.json
```

实测响应（本目标）：

```json
[{
  "relation": ["delegate_permission/common.handle_all_urls"],
  "target": {
    "namespace": "android_app",
    "package_name": "com.app.betika.android",
    "sha256_cert_fingerprints": ["D3:C4:87:...", "...", "..."]
  }
}]
```

### 7.2 判据与用途

| 现象 | 判定 |
|---|---|
| 200 + JSON 数组 + `target.namespace=android_app` + `package_name` | App 标识面泄露成立 |
| 200 但 body 是 `[]` | 已配置但无条目，无泄露 |
| 404 / 403 | 未配置或被 CF/WAF 拦，改用 §3 的 sourcemap 路线取包名 |
| 200 但 body 以 `<` 开头 | SPA fallback，不是真 assetlinks |

拿到 `package_name` 后可做的事：

1. 去 Google Play / apkmirror / apkpure 按包名取官方 APK，反编译（jadx/apktool）拿 App 侧 API 基址、硬编码 key、证书绑定配置；
2. `sha256_cert_fingerprints` 作为官方签名指纹**对照基线**：分析任何第三方样本时，签名一致 → 官方包；不一致 → 重打包/仿冒样本；
3. 包名 + 指纹可反查同一开发者名下其它 App（应用商店详情页的 "更多来自该开发者"）。

### 7.3 定级说明

sourcemap 全量源码 + assetlinks 均属被动读取的静态资产，未触达业务接口；
明文源码中未扫到云密钥/私钥/JWT，故整体定 info-expose（单看 assetlinks 一项为 low）。

## 4. 判据汇总

| 现象 | 判定 |
|---|---|
| `.js.map` 200 + `version:3` + `sourcesContent` 有原文 | 源码级泄露成立 |
| `.js.map` 200 但 body 以 `<` 开头（HTML） | SPA fallback / WAF 质询页，不是真 map |
| `.js.map` 404 但 `.js` 尾部有 `//# sourceMappingURL=data:application/json;base64,` | inline map，base64 解出来一样还原 |
| `.js.map` 404，`.js` 尾部有 `//# sourceMappingURL=xxx.js.map` 却 404 | map 构建后被删，只能看 `.js` 压缩体做字符串提取 |
| 只有 `sources` 无 `sourcesContent` | 中等泄露：路径树 = 功能地图，无原文 |

## 5. 失败时的常见原因

| 现象 | 原因 / 处理 |
|---|---|
| 403 或 body 是 `Just a moment...` / challenge | Cloudflare 质询。换浏览器 UA、带完整 `Accept`/`Accept-Language`/`Sec-Fetch-*` 头，或降低频率 |
| 403 且不带 `/<locale>/` 前缀 | 该站 WAF 规则只放行语言前缀（本例 `/en-ke/`）。把路径挪到 `/<locale>/assets/` 下再试 |
| 404 且体积很小 | map 未发布。查 `.js` 尾部 `sourceMappingURL`；再试 `<chunk>.js.map?<rand>` 绕 CDN 缓存负面命中 |
| chunk 表抽不到 | 打包器版本不同。直接 `grep -oE '[0-9a-f]{16,}' app.js \| sort -u` 拿全部 hash 盲试，或看有没有 `asset-manifest.json` / `manifest.json` |
| 抓几个后开始 429/403 | CDN 限速。单线程 + 间隔 0.3~2s + 轮换出口 IP |
| 批量全是 HTML | 路径前缀错了（多语言站常是 `/<locale>/assets/`），从 index.html 里精确取前缀 |
| 内网/本地代理下全超时 | 系统代理。`--noproxy '*'` 或 urllib 空 `ProxyHandler` |
| 拿到 map 但源码是旧版本 | CDN 对静态资源 `immutable` 长缓存，换 hash 或加查询串 |

## 6. 阴性对照（避免误报）

取一个同目录下不存在的 map，确认它不返回 200+JSON：

```bash
curl -sk -H "User-Agent: $UA" -o /dev/null -w '%{http_code}\n' \
  https://<HOST>/<LOCALE>/assets/__nope__.js.map      # 期望 404 或 SPA HTML
```

再对比 `api.<domain>` 上一个需鉴权接口返回 401/403，说明泄露面仅限于静态构建产物，
而不是整站开放在裸奔 —— 这样定级才落在 info-expose / medium 而不是 critical。

另做密钥扫描阴性对照（本例两站均未命中）：

```bash
grep -aoE 'AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_\-]{35}|sk_live_[0-9a-zA-Z]{24,}|-----BEGIN [A-Z ]*PRIVATE KEY-----|eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.' app.js.map | sort -u
# 无输出 = 无硬编码云密钥/私钥/JWT，定级停在 info-expose（源码/接口面泄露），不要吹成凭据泄露
```