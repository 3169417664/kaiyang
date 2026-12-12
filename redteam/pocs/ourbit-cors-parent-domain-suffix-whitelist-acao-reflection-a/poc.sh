# Ourbit www.ourbit.io CORS 父域后缀白名单（ACAO 回显 + ACAC:true + 缺 Vary:Origin）

## 0. 一句话结论
服务端 CORS 白名单实现为「Origin 主机父域后缀正则匹配」，不是固定 origin 列表。任意
`*.ourbit.io` / `*.ourbit.com` / `*.seebestfirst.com` / `*.seebestsecond.com` 子域（含 DNS 不存在、
含 http:// 明文、含多级 a.b.）都被逐字回显到 `access-control-allow-origin`，且同时下发
`access-control-allow-credentials: true`，所有响应均缺 `Vary: Origin`。
`/ucenter/api/*` 与 `/api/platform/*` 两组鉴权端点与 OPTIONS 预检一致。

## 1. 前置条件 / 环境
- 零账号、零 Cookie、零 Token；目标匿名可达即回显。
- 请求必须带 `Origin` 头（浏览器自动带；curl 必须手工加，否则永远看不到 ACAO）。
- **必须直连**：`curl --noproxy '*'`。`*.ourbit.io` 对平台 mitmproxy 出口 TLS 断连，走代理/平台
  录制代理会得到 000 或改写后的响应头 —— 这是本类判定最大的假阴性来源，本次实测无 traffic 快照。
- 串行 ≥1.0s；只发 GET / OPTIONS，不发任何写请求。
- 固定头：`Accept: application/json`、`language: en-US`、桌面 Chrome UA。

## 2. 快速判定（三条命，先跑这三发）
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
B='https://www.ourbit.io'
P='/ucenter/api/config/mail_suffix'

show(){ curl -sS -m 20 --noproxy '*' -D - -o /dev/null -H "Origin: $1" \
        -H 'Accept: application/json' -H 'language: en-US' -H "User-Agent: $UA" "$B$P" \
        | tr -d '\r' | grep -Ei '^(HTTP/|access-control-allow-origin|access-control-allow-credentials|vary:)'; }

show 'https://www.ourbit.io'          # ① 阳性对照：必须回显自体 origin + ACAC:true
show 'https://abc.ourbit.io'          # ② 命题：不存在的子域也被逐字回显 + ACAC:true
show 'https://evil-rbk235.example'    # ③ 阴性对照：必须没有 ACAO 头（排除 ACAO:* 通配）
```
判读：① ② 有 ACAO 且逐字等于传入 Origin、③ 无 ACAO（但 ACAC 仍可能是 true，属服务端固定下发，
不影响判定）→ 白名单实现过宽成立。若 ③ 也回显，那是「反射任意 Origin」，性质更重，另立条目。

## 3. 完整矩阵（区分"通配"还是"后缀白名单"、点边界、跨父域、scheme）
对 `GET /ucenter/api/config/mail_suffix` 逐个换 Origin，每次间隔 1.05s：

| # | Origin | 期望 | 本次实测（2026-11-13） |
|---|--------|------|------------------------|
| P0 | `https://www.ourbit.io` | 回显+ACAC | 200，ACAO=`https://www.ourbit.io`，ACAC=true |
| P1 | `https://abc.ourbit.io`（DNS 不存在） | 回显+ACAC | 200，ACAO 逐字回显，ACAC=true（3/3 稳定） |
| P2 | `https://a.b.ourbit.io`（多级） | 回显+ACAC | 200，ACAO 逐字回显 |
| P3 | `http://plain.ourbit.io`（明文 scheme） | 回显+ACAC | 200，ACAO=`http://plain.ourbit.io` |
| P4 | `https://foo.seebestfirst.com` | 回显+ACAC | 200，回显 |
| P5 | `https://foo.seebestsecond.com` | 回显+ACAC | 200，回显 |
| P6 | `https://foo.ourbit.com` | 回显+ACAC | 200，回显 |
| N1 | `https://evil-rbk235.example` | 无 ACAO | 无 ACAO（ACAC=true）→ 非通配 |
| N2 | `https://evilourbit.io` | 无 ACAO | 无 ACAO → 点边界正确，非裸子串包含 |
| N3 | `https://foo-bar.ourbit.io`（带连字符） | **无 ACAO** | 无 ACAO（3/3）→ 见 §5 实现细节 |
| N4 | `null` | 无 ACAO | 无 ACAO |

> 注意：`vary` 只有 `Accept-Encoding`，全矩阵看不到 `Vary: Origin`。

## 4. 鉴权端点与预检（证明"跨源带凭据读取的门在服务端是开着的"）
```bash
Q=(-H 'Accept: application/json' -H 'language: en-US' -H "User-Agent: $UA")
O='https://abc.ourbit.io'

curl -sS -m 20 --noproxy '*' -D - -H "Origin: $O" "${Q[@]}" "$B/ucenter/api/user_info"
#   实测：401 | 0B，ACAO=https://abc.ourbit.io，ACAC=true，无 Vary

curl -sS -m 20 --noproxy '*' -D - -H "Origin: $O" "${Q[@]}" "$B/api/platform/member/trade_fee/get"
#   实测：401 | 33B {"code":401,"msg":"Unauthorized"}，ACAO 回显，ACAC=true，无 Vary

curl -sS -m 20 --noproxy '*' -D - -H "Origin: $O" "${Q[@]}" "$B/api/platform/account/sub/spot/asset"
#   实测：200 | 47B {"code":400,"msg":"param digitalId is missing"}，ACAO 回显，ACAC=true

curl -sS -m 20 --noproxy '*' -X OPTIONS -D - -o /dev/null -H "Origin: $O" \
     -H 'Access-Control-Request-Method: GET' -H 'Access-Control-Request-Headers: content-type,language' \
     "${Q[@]}" "$B/ucenter/api/user_info"
#   实测：204 | 0B，ACAO 回显，ACAC=true，allow-methods: POST, DELETE, PUT, GET, OPTIONS → 预检放行
```
同一套 Origin 换成 `https://foo.seebestfirst.com` 结果一致（跨父域同样成立）。
再补一发 `/api/platform/*` 用 `https://foo.seebestfirst.com` 也可复现，证明不是 `/ucenter` 单组配置。

## 5. 实现细节判据（很关键，别把这两类当可利用）
实测发现服务端不是严格比较 origin 字符串，而是用正则从 Origin 里**截取** `[a-z0-9_.]+` 段拼回：

| Origin | 返回的 ACAO | 浏览器侧成立？ |
|--------|-------------|----------------|
| `https://foo-bar.ourbit.io` | 无 ACAO | 不成立（连字符不在字符集内） |
| `https://zzzq-rbk235.ourbit.io` | 无 ACAO | 不成立 |
| `https://x.ourbit.io:8443` | `https://x.ourbit.io`（端口被吃掉） | **不成立**：ACAO ≠ 请求 Origin，浏览器拒绝 |
| `https://x.ourbit.io.` | `https://x.ourbit.io`（尾点被吃掉） | 不成立 |
| `https://ab.ourbit.io.evil.example` | `https://ab.ourbit.io`（截断） | 不成立 |

⇒ **只有「完整 Origin 串与回显值逐字节相等」才算阳性**。这两类截断回显是最容易误报的地方：
只看"有 ACAO 头"就写报告会把不可利用形态当成可利用。
⇒ 反过来，含连字符的子域是**假阴性**陷阱：真实业务子域常带连字符，但正则放不进去；
换一个纯字母数字子域（如 `abc.ourbit.io`）再测一次，别一条 hyphen 子域失败就判"无此问题"。

## 6. 危害判定口径
- 服务端配置本身是"宽松"而非"直接可读数据"：`/ucenter/api/user_info`、`/api/platform/member/trade_fee/get`
  在无会话时是 401，说明数据仍受会话门保护。
- 成立条件是验证者能让受害者的浏览器在**某个被白名单接纳的子域**上加载内容：
  - 任意 `*.ourbit.io` / `*.ourbit.com` / `*.seebestfirst.com` / `*.seebestsecond.com` 子域被接管或存在内容输出；
  - 或 `http://` 明文子域被中间人（需另行核对 Chromium 对 https 页面 + http Origin 的混合内容策略）；
  - 或与该站已有的响应头注入（如 `app.ourbit.io` 路径 CRLF 注入）组合。
- 缺 `Vary: Origin` 是独立风险面：响应随 Origin 变化却不声明，任何共享缓存/中间层都可能把某个
  origin 的 ACAO 复用给另一个 origin。本次 `cf-cache-status: DYNAMIC`（HTML/JSON 面未进边缘缓存），
  故只记为"配置缺陷"，不要直接上报为缓存投毒。
- 未取得真实会话时**不得**按"已实现的跨源读取"上报。本次 Cookie 敏感性对照（Cookie 缺省 vs
  自造 `u_id=68097313`）两次响应均为 401|0B、md5 `d41d8cd98f00b204e9800998ecf8427e` 相同，
  因自造值非真实会话，无法证明响应随 Cookie 变化 → 定 **medium**、写清"可利用性有条件"。

## 7. 失败时的常见原因（逐条排查）
1. **走了代理**：`*.ourbit.io` 对平台 mitmproxy 出口 TLS 断连 → 000/空响应。必须 `--noproxy '*'` 直连。
2. **没带 Origin 头**：curl 默认不发，看不到任何 ACAO，误判"没有 CORS"。
3. **只测了带连字符的子域**：`foo-bar.ourbit.io` 恒无回显（§5），换 `abc.ourbit.io` 重测。
4. **只看有没有 ACAO 头，不比字符串**：`:8443`、尾点、`x.ourbit.io.evil.example` 的截断回显会被误判为可利用。
5. **只打 `/ucenter/api/*`**：`/api/platform/*` 是另一组微服务，需各自验证（两者本次都成立，但不要假设）。
6. **只发 GET，不做 OPTIONS**：浏览器带自定义头（content-type/language）会先预检，预检不过则实际请求不会被发出。
7. **拿 401 当"不成立"**：401 只说明会话门生效，CORS 判定看的是响应头，不是状态码/响应体。
8. **拿 HTTP 页面做缓存结论**：HTML 面 `cf-cache-status: DYNAMIC`，缺 Vary 在本站不构成实际缓存投毒。

## 8. 附：一键矩阵脚本
```bash
#!/bin/bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
B='https://www.ourbit.io'; P='/ucenter/api/config/mail_suffix'
f(){ OUT=$(curl -sS -m 20 --noproxy '*' -D - -o /dev/null -H "Origin: $1" \
      -H 'Accept: application/json' -H 'language: en-US' -H "User-Agent: $UA" "$B$P" | tr -d '\r')
  ST=$(echo "$OUT"|head -1|awk '{print $2}')
  ACAO=$(echo "$OUT"|awk 'tolower($1)=="access-control-allow-origin:"{$1="";sub(/^ /,"");print}'|head -1)
  ACAC=$(echo "$OUT"|awk 'tolower($1)=="access-control-allow-credentials:"{print $2}'|head -1)
  VARY=$(echo "$OUT"|awk 'tolower($1)=="vary:"{$1="";sub(/^ /,"");print}'|tr '\n' '|')
  [ "$ACAO" = "$1" ] && M=ECHO || { [ -z "$ACAO" ] && M=NO || M="TRUNC($ACAO)"; }
  printf '%-52s %-5s ACAO=%-12s ACAC=%-5s VARY=[%s] HTTP=%s\n' "$1" "$M" "${ACAO:--}" "${ACAC:--}" "$VARY" "$ST"
  sleep 1.05; }
for O in https://www.ourbit.io https://abc.ourbit.io https://a.b.ourbit.io http://plain.ourbit.io \
         https://foo.seebestfirst.com https://foo.seebestsecond.com https://foo.ourbit.com \
         https://evil-rbk235.example https://evilourbit.io https://foo-bar.ourbit.io null; do f "$O"; done
```
判据：任一"非本域" Origin 的 `ACAO` 逐字等于该 Origin 且 `ACAC=true` → 白名单过宽成立；
`VARY` 不含 `Origin` → 缺 Vary:Origin 成立。