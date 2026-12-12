# YouTrack /api/* CORS 任意 Origin 反射 + Allow-Credentials:true

## 一、原理与适用面

JetBrains YouTrack 把自有 REST API 全部挂在 `/api/*`，这些路径由**一个全局 CORS 过滤器**统一处理，
并且该过滤器在鉴权之前执行 —— 所以即使匿名请求被 401 拒绝，CORS 响应头也照样完整下发。

过滤器不校验 Origin 归属，而是把请求里的 `Origin` **逐字**写回
`Access-Control-Allow-Origin`，同时恒下发 `Access-Control-Allow-Credentials: true`，
且完全不产生 `Vary: Origin`。

后果：任意第三方网页（`https://evil.example`、`null`、甚至 `http://` 明文源）都能发起带凭据的
跨源请求，浏览器在预检通过后会真正把受害者 Cookie 一起发出去，并把响应读回给攻击者脚本。

**边界（别夸大）**：
- 缺陷只覆盖 YouTrack 自有 `/api/*`。同一主机的 Hub 侧 `/hub/api/rest/*` **不带 ACAO**，
  不要把 Hub 的阴性结果当成整个站点阴性。
- 真正能否读到数据，取决于 YouTrack 会话 Cookie 的 `SameSite`：
  `SameSite=Strict/Lax` 时跨站 fetch 不带 Cookie，实际数据读取不成立，只剩配置缺陷面。
  这一点必须在拿到自有账号后复核；没有账号时只下"配置层成立"的结论。
- 无 `Vary: Origin` 还额外意味着任何缓存层（CDN/反向代理）都可能把 A 源的回包喂给 B 源，
  属于同一条缺陷的放大面。

## 二、前置条件

1. 目标主机可达（Cloudflare 前置不影响判定，本例即 CF 边缘）。
2. 零凭据即可完成服务端语义判定：**不需要账号、Cookie、Token**。
3. 执行机有系统代理 / 平台代理池时，curl 必须加 `--noproxy '*'` 直连。
   走代理最常见的两种假象：代理自己回一个 502/空体（假阴性），或代理重写响应头（假阳性）。
4. 只发 GET / OPTIONS 只读请求，不要打写接口。

## 三、复现步骤（三条判据，全中才算成立）

```bash
H='https://project.safe.trade'      # 换同类目标只改这一行
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# ── 判据 1：简单请求 → 任意 Origin 被逐字反射 + ACAC:true
curl -sS --noproxy '*' -D - -o /dev/null -A "$UA" \
  -H 'Origin: https://evil.example' \
  "$H/api/users/me"
```

期望回显：

```
HTTP/2 401                                   # 401 不影响判定：CORS 头在鉴权前就下发了
access-control-allow-origin: https://evil.example
access-control-allow-credentials: true
                                             # 注意这里没有 Vary: Origin
```

```bash
# ── 判据 2：预检 → 请求方声明的自定义头被原样放行（浏览器才会真正发出带凭据的那一发）
curl -sS --noproxy '*' -D - -o /dev/null -A "$UA" -X OPTIONS \
  "$H/api/issues?fields=id" \
  -H 'Origin: https://evil.example' \
  -H 'Access-Control-Request-Method: GET' \
  -H 'Access-Control-Request-Headers: authorization,x-csrf-token'
```

期望回显：

```
HTTP/2 200
access-control-allow-origin: https://evil.example
access-control-allow-credentials: true
access-control-allow-headers: authorization,x-csrf-token
```

```bash
# ── 判据 3：污染变体 + 阴性对照
# 3a. null / 明文 http:// 源同样被反射
curl -sS --noproxy '*' -D - -o /dev/null -H 'Origin: null'              "$H/api/config" | grep -i access-control
curl -sS --noproxy '*' -D - -o /dev/null -H 'Origin: http://evil.example' "$H/api/config" | grep -i access-control

# 3b. 覆盖面确认：多个 /api/* 端点行为一致
for p in /api/users/me /api/issues /api/projects /api/config; do
  printf '%-16s ' "$p"
  curl -sS --noproxy '*' -D - -o /dev/null -H 'Origin: https://evil.example' "$H$p" \
    | grep -i '^access-control-allow-origin' | tr -d '\r'
done

# 3c. 阴性对照：Hub 侧不应带 ACAO（证明缺陷边界在 YouTrack /api/*）
curl -sS --noproxy '*' -D - -o /dev/null -H 'Origin: https://evil.example' \
  "$H/hub/api/rest/users/me" | grep -i access-control || echo 'no ACAO on Hub = expected'
```

## 四、判据小结

| 观测点 | 阳性 | 说明 |
|---|---|---|
| `Access-Control-Allow-Origin` | 逐字等于自己发的 Origin | 泛反射而非白名单（再用第二个不相干 Origin 复核一次） |
| `Access-Control-Allow-Credentials` | `true` | 缺这条则浏览器不会带 Cookie，降为无危害 |
| 预检 `Access-Control-Allow-Headers` | 原样回显 `authorization,x-csrf-token` | 决定浏览器是否真的发出那一发 |
| `Vary` | 无 `Vary: Origin` | 缓存投毒放大面 |
| 状态码 | 401/200 均可 | CORS 头先于鉴权下发，别用状态码判阴性 |

另用**第二个完全不相干的 Origin** 再发一次：两次都逐字回显才是泛反射；
若只对某后缀/某固定值回显，那是白名单或后缀匹配，属另一类问题（危害口径不同）。

## 五、危害口径

- 配置层（本次实证）：上述头组合成立，任意源可发起带凭据跨源请求。
- 利用层（未实证，需自有账号补）：受害者已登录 YouTrack 且会话 Cookie 允许跨站携带时，
  恶意页可读取 `/api/users/me`、`/api/issues`、`/api/projects` 等返回的议题、项目、用户资料。
- 无 `Vary: Origin`：可尝试通过前置缓存把带 ACAO 的回包沉淀后投喂给其他源。

## 六、常见失败原因（假阴性排查）

1. **走了代理**：一定要 `--noproxy '*'`；代理会剥掉 Origin 或直接回代理页。
2. **只看了 ACAO、没看 ACAC**：`Access-Control-Allow-Origin: *` 且无 credentials 的，浏览器不会带 Cookie，不构成凭据型跨源读取。
3. **被 401 误导**：本类缺陷中 401 是正常现象，必须看响应头而不是状态码/响应体。
4. **打了 Hub 侧路径**：`/hub/api/rest/*` 不带 ACAO，会得出错误的全站阴性结论。
5. **Origin 用了同站值**：用 `https://<目标自身域>` 测不出问题，必须用外域 + `null` + `http://` 变体。
6. **预检未测**：只测简单请求会低估危害；带 `authorization` / `x-csrf-token` 的跨源请求必须先过预检。
7. **多级前置缓存/CORS 归一化**：CF 等边缘有时会改写头，拿不到一致结果时用 `--resolve` 固定源站 IP 复核。