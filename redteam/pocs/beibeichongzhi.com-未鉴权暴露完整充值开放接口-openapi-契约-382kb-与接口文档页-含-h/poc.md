# 充值开放接口契约与文档页未鉴权暴露（复现手册）

## 0. 前置条件
- 目标 `https://<TARGET>` 443 可达。
- 零账号、零 Cookie、零 Token、零特殊请求头。
- 必须直连：`curl -sk --noproxy '*'`（或 `requests.Session()` + `trust_env=False`）；走平台 mitm 代理可能被改写/中断。

## 1. 主判据：匿名下载完整 OpenAPI 契约

```bash
curl -sk --noproxy '*' \
  -o openapi.json \
  -w 'http=%{http_code} size=%{size_download} ct=%{content_type}\n' \
  "https://<TARGET>/api/openapi.json"
```

本次实测期望值：
- `http=200`
- `size=382299`
- `ct=application/json`
- JSON 头：`"openapi":"3.1.0"`、`"x-bb-updated-at":"2026-10-17"`、`info.title="贝贝充值开放接口"`、`info.version="1.5.1"`

结构化清点（不要只看到 200 就结束，必须确认内容确为完整契约）：

```bash
python3 - <<'EOF'
import json
d = json.load(open('openapi.json'))
print('openapi:', d.get('openapi'))
print('info:', d.get('info'))
print('paths:', len(d.get('paths', {})))
print('path list:', list(d.get('paths', {})))
print('schemas:', len(d.get('components', {}).get('schemas', {})))
print('securitySchemes:', list(d.get('components', {}).get('securitySchemes', {})))
EOF
```

本次清点：paths **10 条**、schemas **6 个**、securitySchemes **3 种**；另含全量状态码语义表、公开错误码指南、全量兑换凭证格式清单。

## 2. 文档页同样免鉴权（额外泄露签名算法）

```bash
curl -sk --noproxy '*' -o api-doc.html \
  -w '%{http_code} %{size_download} %{content_type}\n' \
  "https://<TARGET>/api"
```

本次实测期望值：
- `200 125307 text/html`
- 页脚：「文档版本 1.5.1 · 下载 OpenAPI · 此页面禁止搜索引擎索引」
- 正文含「高级 HMAC v1」规范字符串：`METHOD` / `PATH` / `TIMESTAMP` / `NONCE` / `SHA256_HEX(rawBody)`
- 另附 Node.js / PHP 参考实现

## 3. 判据（三条同时成立才算命中）
1. `/api/openapi.json` 返回 200 + `application/json` + 完整 OpenAPI 3.1.0 文档。
2. `info.title` 为目标业务名、`info.version` 有值、`paths` 非空（本次 10 条）。
3. `/api` 文档页 200 且含业务文档页脚/签名规范。

## 4. 失败时的常见原因
- **403/404**：路径前缀不同。按 `/openapi.json`、`/api/openapi.json`、`/api/v1/openapi.json`、`/docs`、`/api` 依次试；也有站点把文档挂在 `/api/docs`。
- **200 但 HTML**：被前置挑战页/欢迎页替换，检查 `Content-Type` 与正文首字节。
- **走代理导致 TLS 失败/响应改写**：必须 `--noproxy '*'` 或 `trust_env=False`。
- **paths 为空或只有骨架**：可能只暴露了占位文档；需确认 `info.version`、`x-bb-updated-at` 与 schemas 是否齐全。
- **把 200 当成功**：判据必须落在 JSON 可解析 + `openapi` 版本 + `paths` 非空三件套上。

## 5. 影响与后续用法
- 直接获得全部接口路径、请求/响应字段、状态码语义、错误码指南、兑换凭证格式清单 ⇒ 后续攻击面清单不用猜。
- 文档页的 HMAC v1 规范（METHOD/PATH/TIMESTAMP/NONCE/SHA256_HEX(rawBody)）与参考实现可用于自算合法请求签名，是接口重放/越权验证的关键前置材料。
- 本条只证明「契约与文档泄露」；接口是否可实际调用、鉴权是否可绕，需按契约逐端点另行验证，不要混为同一结论。