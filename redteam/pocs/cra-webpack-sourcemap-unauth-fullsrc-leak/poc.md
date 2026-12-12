# CRA/webpack 生产 source map 匿名下发 → 全量前端源码

## 适用形态
- 目标为 Create React App / webpack 生产构建：首页 `<script src="/static/js/main.<hash>.js">`
- 静态资源由 IIS / Azure App Service / Nginx / CDN 直出，发布时未删除 `*.map`
- 同一域名家族常见**多个 CRA 子站共用一套构建配置**（支付端、授权/consent 端、商户端…），
  必须逐个子域都试，不要只测主站

## 复现（零凭据）

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# 1) 首页取真实 bundle 名（不要猜 hash）
curl -sk --noproxy '*' -A "$UA" "https://<HOST>/" -o index.html
grep -oE '/static/js/[A-Za-z0-9._-]+\.js' index.html | sort -u

# 2) bundle 尾部确认 sourceMappingURL
curl -sk --noproxy '*' -A "$UA" "https://<HOST>/static/js/main.<hash>.js" -o main.js
tail -c 200 main.js

# 3) 下载 map 并校验结构
curl -sk --noproxy '*' -A "$UA" -D hdr.txt -o main.js.map \
  "https://<HOST>/static/js/main.<hash>.js.map"

python3 - <<'EOF'
import json
d = json.load(open('main.js.map'))
sc = d.get('sourcesContent') or []
print('version', d.get('version'), 'sources', len(d.get('sources', [])),
      'nonempty sourcesContent', sum(1 for x in sc if x), '/', len(sc))
print([s for s in d['sources'] if 'node_modules' not in s][:30])
EOF
```

期望：`HTTP 200` + 数百 KB~数 MB + `version 3` + sourcesContent 非空。
注意 CRA + IIS/Azure 场景 `content-type` 常是 `text/plain`，不要因 content-type 判死。

## 批量还原源码树 + 端点收割

```python
import json, os, re
d = json.load(open('main.js.map'))
out = 'src_tree'; os.makedirs(out, exist_ok=True)
pat = re.compile(r'(/v\d+/[A-Za-z0-9/_{}.-]+|/api/[A-Za-z0-9/_{}.-]+|https?://[A-Za-z0-9._-]+)')
hits = set()
for p, c in zip(d.get('sources', []), d.get('sourcesContent') or []):
    if not c:
        continue
    fp = os.path.join(out, p.lstrip('/').replace('..', '_'))
    os.makedirs(os.path.dirname(fp) or out, exist_ok=True)
    open(fp, 'w', errors='ignore').write(c)
    hits.update(pat.findall(c))
print('\n'.join(sorted(hits)))
```

源文件名一般**不带 `src/` 前缀**（如 `pages/steps/StepOne.js`、`redux/.../action.js`、
`decidirhelper.js`、`trackingEvents.js`），按 `sources` 数组实际值取，别照抄别处的 `src/actions/Action.js`。

收割重点：
- 后端 API 基址与具体路径（含 public 端点，可直接转为未授权测试目标）
- 鉴权头形态（是否裸 `authorization: <token>`、有无 Bearer）
- 业务流程参数：`redirect_uri`、`state`、`wallet_id`、`identifier`、`uuid` 等
- `process.env.REACT_APP_*` 变量名（值已内联进 bundle，需回主 bundle 再 grep）
- 第三方 SDK 厂商与端点（支付 SDK、埋点、KYC）
- 埋点事件名、路由与业务状态机

## 判据表
| 现象 | 结论 |
|---|---|
| 200 + JSON 可解析 + version=3 + sourcesContent 非空 | source map 真实下发，源码泄露成立 |
| 200 + HTML（SPA fallback） | 不存在，被路由接管 |
| 404 / 403 | 构建关了 map 或静态层拦截 |
| 只有 sources 路径、sourcesContent 为空 | 仅文件名泄露，价值低，按 info 记 |

## 实测样本（两站，同一构建模式）
- **企业收款/支付前端**：`main.eddca5a1.js.map` → 200，1,874,677 B，last-modified 2023-10-25，
  version=3 / sources=213 / sourcesContent 213/213 非空。响应头 `set-cookie: ARRAffinity=...;
  Domain=<internal>.azurewebsites.net` 顺带泄漏源站主机名。
  源码可读实证：`decidirhelper.js`（Decidir 支付 SDK `setPublishableKey`，取值自
  `REACT_APP_DECIDIR_PUBLIC_API_KEY` / `REACT_APP_DECIDIR_END_POINT_API`，端点为
  `https://live.decidir.com/static/v2.5/decidir.js`）、`pages/steps/StepOne.js`（15,615 B，
  卡号/持卡人/证件号/有效期/CVV 的 redux 字段与提交流程）、`StepTwo~StepFour.js`、
  `redux/*Reducer`、`trackingEvents.js`（GA 事件名 `..._Payment_Link_*`）。
  还原出 API 基址 `business-payments.<domain>`、`POST/GET /payment`；
  Decidir 的 key 是 **publishable key（公开物）**，不算服务端凭据。
- **授权/consent 前端**：`main.cb943ce6.js.map` → 200，约 2.24 MB，466 个 sourcesContent。
  还原出 `/v1/public/pull-transfer-consent`、`/confirmation` 的调用与
  `redirect_uri` / `state` / `wallet_id` 参数，直接支撑后续 consent 流程测试。

## 未发现项（避免重复投入）
对 payment 站 213 份 sourcesContent 全量 grep：`AKIA`=0、`sk_live`=0、`Bearer `=0、
`api_key`=0、`apiKey`=0；`password` 命中 6 次均来自 node_modules 文档/常量。
结论：这是**源码与业务流程/内部路由结构泄露**，不是凭据泄露，定级 low。

## 修复建议
生产构建设 `GENERATE_SOURCEMAP=false`；或发布时删除 `*.map` 并在静态层对 `**/*.map` 统一 404；
确需 map 时只内网上报 Sentry，不公开托管。多子站要统一治理，漏一个等于全漏。