# /api/v1/recharge/* 零凭据「路径 / 方法存在性」三层分叉 oracle（复现手册）

## 一句话结论

同一台 Next.js 代充/兑换站上，`/api/v1/recharge/*` 族在**零凭据**下把三种情形渲染成三条完全不同的响应栈，因而构成无需任何账号的**路径枚举 + 方法枚举** oracle：

| 情形 | 状态码 | Content-Type | 体积 | 关键头 |
|---|---|---|---|---|
| 路由存在（方法正确） | 401 | application/json | **恰 100B**，md5 固定 | — |
| 路由不存在 | 404 | text/html | 约 **16605B**（Next 错误页） | `data-dpl-id` 在正文 |
| 路由存在（方法错误） | 405 | — | **0B** | `allow: OPTIONS, POST` |
| 路由存在（OPTIONS 预检） | 204 | — | 0B | 同样回显 `allow:`，**无** ACAO |

业务层本身鉴权严密（22 种凭据变体响应逐字节一致），**本条不含任何绕过**，只做暴露面测绘。

> 与既有条目的关系（避免重复劳动）：
> - 契约层泄露见同产品另一条（`/api/openapi.json` + `/api` 文档页，382KB / 10 paths）——先用它拿路径清单，再用本条 oracle 确认**不在契约里的**路径。
> - 同主机 `/api/gpt-<子系统>/*` 也曾用「业务 JSON vs Next 404 HTML」二分法定参，属同一判据在另一前缀上的应用；本条新增的是**方法轴**（405+Allow / OPTIONS 204）与**鉴权变体不变的固定 100B/md5 基线**，不要重复手搓。

## 0. 前置条件

- 目标 443 可达；**零账号 / 零 Cookie / 零 Authorization / 零 API-Key / 零签名**。
- **必须直连**：`curl --noproxy '*'`（或 `requests.Session()` + `trust_env=False`）。本族在平台 mitm / 企业代理下会出现 502、TLS EOF 或响应被改写 → 全套假阴性，这是第一大坑。
- 串行 ≥2s；单条路径 4 发请求即可定性；批量枚举控制在 ≤50 次/入口、≤5 分钟（只做存在性，不做字典爆破）。
- 只投**格式合法但肯定不存在**的业务值（如 `{"code":"BB-PLUS-0000-0000-0000"}`），不投真实卡密。

## 1. 四发定型（可直接复制执行）

```bash
H='https://<TARGET>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
J='Content-Type: application/json'
BODY='{"code":"BB-PLUS-0000-0000-0000"}'

# ① 存在路由基线：期望 401 / application/json / 100B
curl -sS -k --noproxy '*' -A "$UA" -D h1 -o b1 \
  -w '%{http_code} %{size_download} %{content_type}\n' \
  -X POST "$H/api/v1/recharge/check" -H "$J" -d "$BODY"
md5sum b1     # 期望 2bb20609bb3d0358afd841ccab55f419
cat b1

# ② 不存在路由负控：每轮换随机名，避免 CDN/日志归并
curl -sS -k --noproxy '*' -A "$UA" -D h2 -o b2 \
  -w '%{http_code} %{size_download} %{content_type}\n' \
  -X POST "$H/api/v1/recharge/nonexistent_$RANDOM$RANDOM" -H "$J" -d "$BODY"
grep -o 'data-dpl-id="[^"]*"' b2 | head -1

# ③ 方法枚举：同一条真实路径换 GET
curl -sS -k --noproxy '*' -A "$UA" -D h3 -o b3 -w '%{http_code} %{size_download}\n' \
  "$H/api/v1/recharge/check"
grep -i '^allow:' h3        # 期望 allow: OPTIONS, POST

# ④ 预检：确认 Allow 回显 + 无宽松 CORS
curl -sS -k --noproxy '*' -A "$UA" -D h4 -o b4 -w '%{http_code} %{size_download}\n' \
  -X OPTIONS "$H/api/v1/recharge/check" \
  -H 'Origin: https://evil.example' -H 'Access-Control-Request-Method: POST'
grep -iE '^(allow|access-control-allow-origin):' h4
# 期望 204 / 0B / allow: OPTIONS, POST / 无 Access-Control-Allow-Origin
```

实测样本（存在路由的固定信封，100B）：

```json
{"code":"AUTH_INVALID","data":null,"message":"请求认证失败","request_id":null,"success":false}
```

## 2. 批量判读规则

一次探测记录五元组：`http_code | size_download | content_type | md5(body) | allow`。

- `401 + application/json + 100B + md5=2bb20609…` → **路由存在**，且已进入统一鉴权层（handler 已注册）。
- `404 + text/html + 约 16.6KB`（正文含 `<!DOCTYPE html>`、`/_next/static/`、`data-dpl-id`）→ **路由不存在**，落到 Next.js 路由层兜底。
- `405 + 0B + allow: ...` → **路由存在，方法不对**；`allow` 直接给出该方法集（本例 `OPTIONS, POST`）。
- `204 + 0B + allow: ...`（OPTIONS）→ **路由存在**；同时不返回 ACAO ⇒ 无跨域面，oracle 只能同源/服务端使用。
- 其它形态（200 HTML、302、9B `Not found`、85B `Cannot POST ...`）→ **不是本部署**，先停下来做 host/构建校准，别继续枚举。

批量模板（判据在本地算，别只看状态码）：

```bash
H='https://<TARGET>'; UA='Mozilla/5.0 ... Chrome/131.0.0.0 Safari/537.36'; J='Content-Type: application/json'
for p in $(cat paths.txt); do            # 每行一个 /api/v1/... 路径
  code=$(curl -sS -k --noproxy '*' -A "$UA" -m 15 -D /tmp/hh -o /tmp/bb \
        -w '%{http_code}|%{size_download}|%{content_type}' \
        -X POST "$H$p" -H "$J" -d '{"code":"BB-PLUS-0000-0000-0000"}')
  echo "$p|$code|$(md5sum /tmp/bb | cut -c1-32)|$(grep -i '^allow:' /tmp/hh | tr -d '\r')"
  sleep 2
done
```

## 3. 先拿路径清单，再用 oracle 补差集（成本最低的顺序）

三条匿名可取的契约件（零凭据，同样必须直连）：

```bash
# a) 完整 OpenAPI 契约：200 + application/json，实测 382299B
curl -sS -k --noproxy '*' -o openapi.json -w '%{http_code} %{size_download} %{content_type}\n' \
  "$H/api/openapi.json"
python3 - <<'EOF'
import json; d=json.load(open('openapi.json'))
print(d.get('openapi'), d.get('info'), len(d.get('paths',{})))
print(list(d.get('paths',{})))
print(list(d.get('components',{}).get('securitySchemes',{})))
EOF
# 期望 openapi=3.1.0、info.version=1.5.1、paths=10、schemas=6、securitySchemes=3

# b) 文档页：200 + text/html（体积随构建/改版浮动，实测 98–125KB，勿用字节数当唯一判据）
curl -sS -k --noproxy '*' -o api-doc.html -w '%{http_code} %{size_download} %{content_type}\n' "$H/api"
grep -oE 'METHOD|PATH|TIMESTAMP|NONCE|SHA256_HEX\(rawBody\)|HMAC v1' api-doc.html | sort -u

# c) 参考客户端：200 + JS，实测 33394B；从这里抄请求构造与错误码映射，别猜参数名
curl -sS -k --noproxy '*' -o client.mjs -w '%{http_code} %{size_download} %{content_type}\n' "$H/api/client.mjs"
grep -nE 'HMAC|nonce|timestamp|Authorization|recharge' client.mjs | head -40
```

工作流：**契约里已列的路径 → 跳过探测**；契约外但前端 chunk / client.mjs 里出现过的候选路径 → 用第 1 节的四发定型逐条确认。这样既省请求，又能把「未公开的 /api/v1 面」补全。

## 4. 指纹价值（跨目标复用点）

- 该 100B 信封与 `AUTH_INVALID` 结构是**部署级常量**：22 个鉴权变体（零凭据 / 空 Bearer / 垃圾 Bearer / 畸形 JSON / 同源 Origin / XFF 伪造 / HMAC 缺 nonce / 缺 timestamp / 垃圾签名 / 短 nonce / timestamp=0、+86400、-600）响应体 md5 全部 = `2bb20609bb3d0358afd841ccab55f419`。也就是说 **401 的形态与凭据无关**，可作为可信基线；反过来，一旦 md5 变了说明换了构建或前置了 WAF，需重新标定。
- 记录 `data-dpl-id`（本例 `dpl_20261109T120620971Z_bfccc83401d37cce`）：确认前后两次探测打在同一构建上；换租户/换构建后 404 页体积会小幅漂移（同族已见 16601B / 16605B）。
- 同 deployment 往往有多个租户域，路由表通常一致；但**必须逐域校准** 404 兜底形态，别把一个域的结果直接套到另一个域。

## 5. 失败时的常见原因（按出现频率排序）

| 现象 | 原因 / 处置 |
|---|---|
| 000 / TLS EOF / 502 / 响应被截断 | 走了代理。改 `curl --noproxy '*'` 或 `requests(trust_env=False)`，这是本族第一号假阴性。 |
| 所有路径都回同一大 HTML 404（含首页导航） | 打到的是前端静态域或错误 vhost，不是有 API 路由的 host；换 host / 用 `--resolve` 钉源站但要保留正确 SNI+Host。 |
| `404` 但只有 9B「Not found」或 85B `Cannot POST ...` | 另一套部署/裸 IP 直连；与本条无关，不要继续。 |
| 把所有 `405` 记成「不存在」 | 405 + `allow` 恰恰说明**存在**，只是方法错；它同时给出该路由允许的方法集。 |
| 只看状态码不看 Content-Type/体积 | 401 JSON 与 404 HTML 都可能出现在同一状态码族里；必须五元组一起记（code/size/CT/md5/allow）。 |
| 100B 断言失败但业务仍正常 | 构建升级导致文案/字段变化。以「可解析 JSON + 含稳定错误码（如 AUTH_INVALID）+ 22 变体逐字节一致」为准，长度与 md5 每次重新标定。 |
| 偶发 429 / 连接被掐 | 降速到 ≥2s/发；本族按入口有限速，遇 429 直接停 60s，不要并发。 |
| OPTIONS 回 204 但没有 `allow` | 该层未暴露方法集，退回用「同路径换方法」探 405；两次结论不一致则以 405 为准。 |

## 6. 边界（不要超卖）

- 已证实：路径存在性、方法集、构建指纹、契约与文档匿名可得。
- **未证实也不包含**：任何鉴权绕过、参数级越权、数据读取。业务层返回的 401 是真实的鉴权拒绝，不要把它当作「可打」。
- 定级：low（暴露面测绘）。只有在后续用契约/客户端定参并验证出真实数据面时，才按对应漏洞另行定级。