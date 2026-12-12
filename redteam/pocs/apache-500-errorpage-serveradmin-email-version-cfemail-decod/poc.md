# Apache 原生错误页未收敛：精确版本 + 内部端口 + ServerAdmin 邮箱（含 Cloudflare data-cfemail 离线解码）

两个独立实例、两条触发路径，同一条根因（`ServerTokens` / `ServerSignature` 未收敛，`ErrorDocument` 未自定义）：

| 实例 | 触发路径 | 泄露 |
|---|---|---|
| A. `parrotwg-ph.org`（task#267 / finding_id=4155） | **405**（`PUT /`）+ **403**（`GET /assets/`） | `Apache/2.4.52 (Ubuntu) Server at <host> Port 80` ⇒ 精确版本 + **内部监听端口 80** |
| B. `joo-casino-joo.com`（task#268 / finding_id=4147） | **500**（`GET /register/` 等） | 版本 + `ServerAdmin` 邮箱（CF 混淆后可离线还原） |

★ 两条路径要**都试**：站点常自定义 404，但忘了 405/403 与 500 也是原生页。

## 1. 判据与原理

Apache 原生错误页页脚统一输出：
```html
<address>Apache/2.4.52 (Ubuntu) Server at example.com Port 443</address>
```
`Port` 是**源站实际监听端口**（本例 80 ⇒ 证明 Cloudflare 之后还有一段 HTTP 回源，可据此选后续打点方式）。
若配置了 `ServerAdmin`，页内还会渲染 mailto；CF 会把它转成 `data-cfemail` 混淆链接：
```html
<a href="/cdn-cgi/l/email-protection" class="__cf_email__" data-cfemail="e8898c858186...">[email protected]</a>
```
**解码规则：首字节是密钥，其余每字节与之异或**（完全离线）：
```python
b = bytes.fromhex("e8898c858186a8828787c58b899b818687c5828787c68b8785")
k = b[0]
print(''.join(chr(c ^ k) for c in b[1:]))     # → admin@example.com
```

## 2. 前置

- 目标为 Apache 直出/前置，且 `ErrorDocument` 未自定义；
- 零账号 / 零 Cookie；
- 必须直连 `curl -sk --noproxy '*'`（本类站点经平台代理常 TLS EOF → 000 假阴性）。

## 3. 路径 A：405 / 403 触发（不需要 500，成功率更高）

```bash
H='https://<target>'; UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# ① 非允许方法 → 405 原生页（allow 头同时暴露允许的方法集）
curl -sk --noproxy '*' -A "$UA" -X PUT -D - "$H/"      -o put405.html
curl -sk --noproxy '*' -A "$UA" -X PROPFIND -D - "$H/" -o propfind.html
# ② 目录禁止访问 → 403 原生页
curl -sk --noproxy '*' -A "$UA" -D - "$H/assets/"      -o assets403.html

grep -oE 'Apache/[0-9.]+ \([A-Za-z]+\) Server at [^<]*' put405.html assets403.html
# 实测：Apache/2.4.52 (Ubuntu) Server at <host> Port 80
```

### ★ 阴性对照（必做，否则会把 CF 自产的 405 当成源站）
```bash
curl -sk --noproxy '*' -X TRACE -D - "$H/" -o trace405.html
# → HTTP/2 405 / 557B / cf-ray: - ；body 为 <hr><center>cloudflare</center>，**无 Apache 字样**
```
判据：**405 页里出现 `Apache/x.y.z (Distro) Server at ... Port ...` 才是真穿到源站**；
只有 `<center>cloudflare</center>` 的是 CF 边缘自产（不同方法被 CF 拦在不同层，别混为一谈）。

## 4. 路径 B：500 + ServerAdmin 邮箱

```bash
# ① 找稳定 500 的真实路径（多看几个候选）
for p in /register/ /bonus/ /app/ /en-au/ /index/; do
  curl -sk --noproxy '*' -A "$UA" -o /dev/null -w "$p %{http_code} %{size_download}\n" "$H$p"; done
curl -sk --noproxy '*' -A "$UA" -D h500.txt -o e500.html "$H/register/"

# ② 取混淆串 + 版本行
grep -oE 'data-cfemail="[0-9a-f]+"' e500.html
grep -oE 'Apache/[0-9.]+ \([A-Za-z]+\) Server at [^<]*' e500.html

# ③ 离线解码
python3 - <<'PY'
import re
html = open('e500.html', encoding='utf-8', errors='replace').read()
for h in set(re.findall(r'data-cfemail="([0-9a-f]+)"', html)):
    b = bytes.fromhex(h); k = b[0]
    print(h, '->', ''.join(chr(c ^ k) for c in b[1:]))
PY
```
稳定性判据：同一 ServerAdmin 在**多条不同路径**取到的 `data-cfemail` 密文各不相同、解码后**完全一致**
（本例 `/register/`、`/bonus/`、`/en-au/` 三处一致）⇒ 确为同一配置，不是某条链路的偶发。

## 5. 阴性对照（两条路径都要做）

```bash
# ① 虚构路径：期望 404 且正文无 data-cfemail、无 ServerAdmin、无 Apache 版本行
curl -sk --noproxy '*' -A "$UA" -o neg.html -w '%{http_code}|%{size_download}\n' "$H/foobar$RANDOM/"
grep -c 'data-cfemail' neg.html    # 期望 0

# ② TRACE（见 §3 的 CF 对照）
```
- 若虚构路径也返回同样的邮箱/版本文案 ⇒ 是**通用错误页模板**（配置泄露仍成立，但价值降一档，别写成"业务链路泄露"）。
- 若任意路径都 200/自定义页 ⇒ 该站已自定义 `ErrorDocument`，本条不成立。

## 6. 常见失败原因

| 现象 | 原因 / 处理 |
|---|---|
| 000 / TLS EOF | 走了代理，必须 `--noproxy '*'` |
| 任意方法都 405 但无 Apache 字样 | 拦在 CF 边缘，没穿到源站；换方法（PUT/PROPFIND/PATCH/DELETE 都试） |
| 任意路径都 200/404 | 站点自定义了 `ErrorDocument` ⇒ 本条不成立 |
| 500 页无邮箱 | `ServerAdmin` 未配或 `ServerSignature Off`；只有版本行也能算「配置未收敛」但价值降一档 |
| 404 页也有邮箱 | 通用模板，别写成"业务链路泄露" |
| `data-cfemail` 解出乱码 | 按**字节**异或而不是按字符（多字节口径错） |
| 页面被 CF 缓存 | 加 `?$(date +%s%3N)`；错误页一般 `cf-cache-status: DYNAMIC` |

## 7. 影响与边界（诚实口径）

- 泄露内容：源站 Web 服务器精确版本（`2.4.52 (Ubuntu)`）、内部监听端口（`Port 80`）、站点真实主机名，以及（若配置了）ServerAdmin 邮箱。
- 价值：版本指纹可对齐该发行版包的已知 CVE 区间（2.4.52 处于多个已知 CVE 区间内）与规划绕过路径；端口 80 说明回源是 HTTP，可直接针对源站做 Host/明文面探测。
- **不成立**：未据此取得任何权限、未登录任何后台、未验证邮箱真实性（只是配置值）、未做任何口令尝试。

## 8. 修复建议

```apache
ServerTokens Prod
ServerSignature Off
ServerAdmin   # 改成不敏感的团队别名邮箱，或干脆不配
ErrorDocument 405 /errors/405.html
ErrorDocument 403 /errors/403.html
ErrorDocument 500 /errors/500.html
```