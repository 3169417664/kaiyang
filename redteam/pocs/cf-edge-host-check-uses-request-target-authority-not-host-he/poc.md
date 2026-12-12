# Cloudflare 边缘 Host 准入：校验 authority 而非 Host 头（absolute-form 穿透）

## 适用场景
Cloudflare 前置站点出现这种组合：
- 直接把 `Host` 改成白名单外的值（`localhost`、`evil.example`）→ **403 + CF 固定模板页**；
- 但站点本身正常访问 200。
此时不要停在「Host 白名单生效」，要再问一句：**CF 校验的到底是 Host 头，还是请求行里的 authority？**
HTTP/1.1 允许两种请求行形态：`GET /path HTTP/1.1`（origin-form，authority 只在 Host 头）与 `GET https://host/path HTTP/1.1`（absolute-form）。RFC 7230 §5.4 要求代理在 absolute-form 下**忽略收到的 Host 头，用 request-target 的 authority 替换**。CF 未落实该替换，导致校验维度选错。

## 前置
- 零凭据；目标域名可达；
- **必须 `curl --noproxy '*'` 直连**：本机 mitm / 企业代理常把 absolute-form 强制改回 origin-form，直接毁掉结论；
- 用 `-v` 或 `--trace-ascii` 确认真正发出的请求行。

## 第 1 步 基线：origin-form + 白名单外 Host → 403
```bash
curl -sk --noproxy '*' -D - -o /dev/null \
  -H 'Host: localhost' \
  'https://my-gpt.net/api/health' \
  -w '\n[%{http_code} %{size_download}B]\n'
```
期望：`403` + 约 `553B`、`content-type: text/html`、正文是 Cloudflare 页面。⇒ 边缘确有 Host 准入控制。

## 第 2 步 主判据：同一 Host，请求行改 absolute-form → 200
```bash
curl -sk --noproxy '*' --request-target 'https://my-gpt.net/api/health' \
  -H 'Host: localhost' \
  'https://my-gpt.net/api/health' \
  -w '\n[%{http_code} %{size_download}B]\n'
```
`--request-target` 把请求行写成 `GET https://my-gpt.net/api/health HTTP/1.1`。
期望：`200` + `11B`、`{"ok":true}`（与不带任何异常头的正常基线一致）。
**关键对照**：只改 Host 不改请求行仍是 403；只改请求行就 200 ⇒ 差异来自请求行形态，不是 Host 被放过。

## 第 3 步 证明与 Host 具体值无关
同第 2 步，替换：
- `Host: evil.example` → 仍 200/`{"ok":true}`
- `Host: 127.0.0.1` → 仍 200
⇒ CF 完全不看 Host 头，看的是 `https://my-gpt.net/...` 里的 authority。

## 第 4 步 非 GET 也成立
```bash
curl -sk --noproxy '*' --request-target 'https://my-gpt.net/api/<业务端点>' \
  -H 'Host: localhost' -H 'Content-Type: application/json' -d '{...}' \
  -w '\n[%{http_code}]\n'
```
期望：与正常基线同档的应用层响应（本例 `400 CHECKOUT_IDENTITY_INVALID`），而不是 CF 403 页。
⇒ 穿透不是 GET 特例。

## 第 5 步 危害定级（必须做，决定 low / medium / high）
逐项验证属主是否消费 Host：
1. **绝对 URL 生成**：absolute-form + `Host: localhost` 取 `/admin`，grep `canonical`、`og:url`、JSON-LD——全部硬编码 `https://<真实域>/...` ⇒ 无回显点。
2. **重定向**：`--request-target '//api/health'` 取 301，`Location` 是否随 Host 变——本例固定，不随。
3. **边缘缓存**：带异常 Host 连打两次，第二次 `x-cache: HIT` 且响应头**没有** `Vary: Host` ⇒ CF 缓存键不含 Host（缓存投毒的必要条件之一）。
4. **X-Forwarded-Host**：发 `X-Forwarded-Host: evil.example`，页面/链接是否变化——本例不被信任。
只要 1~4 全阴，结论只能是「边缘校验维度选错」的配置缺陷，severity low；若任一项阳性（Host 进入 Location / HTML / 邮件 / 密码重置链接 / 回调 URL），升级为中高危并另立条目。

## 判定表
| 观测 | 含义 |
|---|---|
| origin-form + `Host: localhost` → 403/553B | 边缘 Host 准入在位 |
| absolute-form + 同一 `Host` → 200 | 校验对象是 request-target 的 authority |
| `Host: evil.example` 也 200 | 与 Host 值完全无关 |
| 上游 canonical/Location 全硬编码真实域 | 无可利用输出点 → low |

## 失败 / 误判排查
1. **403 是应用层 JSON**（不是 CF 模板页）⇒ 是源站拦的，与边缘无关，另判。
2. `--request-target` 回 `400/501` 而不是 200：CF 或协议层不接受 absolute-form，先加 `--http1.1` 重试；仍不行则本条不成立。
3. **走代理必假阴性**：多数代理会重写请求行为 origin-form。`--noproxy '*'` + `--trace-ascii` 核对首行。
4. 若 200 但内容不是业务体（比如 CF 默认页），说明打到了错误 vhost，检查 SNI 与 `--resolve`。
5. 只改 Host 不改请求行的 403 是**正常**的，不要把它当成本条的对照失败。

## 边界
- 不是「CF WAF 通用绕过」：只影响按 Host 头做站点/租户准入这一层规则；WAF 规则、速率限制、Bot 管理不受影响。
- 本次只验证了 my-gpt.net 一个 zone；换目标按第 1~4 步重放，换域名即可。
- 上游不消费 Host 时无实际攻击面，报告口径应写「边界校验维度与 RFC 不一致」，不要写成「Host 头注入」。

## 复现产物
脚本与逐发响应落盘：`/root/artex/data/tasks/215/i98498/`（hostsrc.py、ab.py、loc.py、cache.py、posttest.py、final.py）。