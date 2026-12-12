# GoFrame 根级通配 handler：路由三态判据（404/9B · 401/41B · 502/0B）

## 1. 现象与本质

同一 GoFrame 进程（`Server: GoFrame HTTP Server`）里可以挂一条**不在 eps 路由表中登记、也不经过
`BaseAuthorityMiddleware`** 的根级通配 handler。它对任意尾段请求恒定返回：

```
HTTP/1.1 502 Bad Gateway
Content-Language:
Content-Length: 0
[0 bytes]
```

关键特征：**没有 `Server: GoFrame HTTP Server`、没有 `Trace-Id`** —— 与框架自身应答形态明显不同，
说明该响应不是 GoFrame 默认 404/业务 handler 产出的，而是另一套转发组件立即失败的结果。

它既不是「路由未注册」（9B 默认 404），也不是「鉴权拦截」（401/41B），也不是「正常业务」（200），
稳定落在**第三态**。价值：
- 暴露面登记：又一条此前零记录、位于身份层之外的挂载点；
- 资产画像：可外部零成本判定「该实例存在内部转发组件 / 是裁剪构建」。

**不可利用**：无回显（0 字节）、无参数分叉、无状态变更。

## 2. 前置条件

- 目标为 GoFrame 站点，且已知其 `BaseAuthorityMiddleware` 只绑 `/admin/*`（见 kb:
  `goframe-baseauthority-middleware-admin-prefix-scope-gap`）。
- 零账号 / 零 Cookie / 零 Authorization / 零请求体；全程只读 GET。
- **必须** `curl -sS --noproxy '*' -m 15` 直连源站 IP（走代理会改写响应或改 TLS 指纹 → 假阴性）；
  串行 ≥3.4s，零并发，不跟随跳转。

## 3. 判据三档基线（先做，防 WAF/反代伪造）

```bash
T=http://<IP>:<PORT>
# ① 未注册基线：随机路径
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' "$T/zzrand_$RANDOM"
#   期望 404 / 9 字节 / text/plain / body "Not Found" / 带 Server + Trace-Id
# ② 已知业务 handler（进入业务逻辑）
curl -sS --noproxy '*' "$T/status"          # 期望 200 / 28B {"detail":"Carid is empty."}
# ③ 鉴权在位（/admin 前缀）
curl -sS --noproxy '*' "$T/backend-api/models"   # 期望 401 / 57B "Your login has expired..."
```

三档稳定（404/9B、200/28B、401/57B）后才能把第四种形态认定为「新挂载」。

## 4. 主证据：通配 handler 的第四形态

```bash
curl -sS --noproxy '*' -D - "http://<IP>:<PORT>/proxy/a"
# 期望：HTTP/1.1 502 Bad Gateway / Content-Length: 0 / 0 字节 / 无 Server、无 Trace-Id
# body bytes: 0 ；md5 = d41d8cd98f00b204e9800998ecf8427e
```

## 5. 四维零差分矩阵（判定「不是单条精确路由」）

全部应返回逐字节相同的 502/0B：

| 维度 | 请求 | 结论 |
|---|---|---|
| 路径深度 | `GET /proxy/a`、`GET /proxy/abc/def` | 深层同样命中 ⇒ 通配 `/*`，不是精确路由 |
| 路径编码 | `GET /proxy/http:%2f%2f127.0.0.1:22` | 编码段也不影响 ⇒ 不是 URL 解析型转发 |
| query 参数 | `GET /proxy/a?url=http://127.0.0.1:22/` | 仍 502/0B ⇒ **不构成 SSRF 原语**，URL 取值不进入可控转发分支 |
| HTTP 方法 | `POST /proxy/a`（`Content-Type: application/x-www-form-urlencoded`，零体） | 仍 502/0B ⇒ 不经过 BaseAuthority（后者对 `/admin/*` 返 401/41B） |
| Host 头 | `Host: <其他已知 vhost>` | 仍 502/0B ⇒ 与 Host 路由无关 |

边界对照：`GET /proxy`、`GET /proxy/`、`GET /proxyres*/`、`GET /proxyres*/a` → **404/9B**
（无尾段不匹配、同前缀不同字面量不匹配）⇒ 确证是 `/proxy/*` 通配而非前缀级 catch-all 假阳性。

## 6. 跨端口对照（排除全站放行 / WAF 统一拦截）

```bash
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' "http://<同一IP>:<另一端口>/proxy/a"
# 期望 404 / 9B，与随机路径同形
```

同机另一端口 404/9B ⇒ 这是**该端口这套构建独有的根级路由**，不是全站策略、
也不是 WAF 统一拦截（WAF 通常不会只拦一个端口的一个前缀且返回 0 字节 502）。

## 7. 时延定性：进程内立即失败，而非上游超时

```bash
for i in 1 2 3; do
  curl -sS --noproxy '*' -o /dev/null -w '%{time_total}\n' "http://<IP>:<PORT>/proxy/a"
done
# 实测 0.0228s / 0.0208s / 0.0269s
# 对照：404 负控 0.0243s ；真实 handler /status 0.0200s
```

三者同一量级（≈20ms）⇒ handler 在进程内立即判定失败并返回 502；
若是对上游建连超时，时延会 ≫1s（通常 3s/10s 档）。

## 8. 符号侧归属（推断，证据强度 inferred）

若同实例匿名 pprof 可读（`/debug/pprof/heap?debug=1`），从 heap 抽 `backend/` 符号：
- 本次抽到 78 个 backend 符号，唯一语义匹配的 handler 名与 `/proxy/*` 前缀**并不同构**，
  故「该 handler 即 `/proxy/*`」只能标 **inferred**，不要写成确证。
- heap 中无任何资金/佣金/提现/兑换类应用层符号 ⇒ 该通配面不承载资金语义，
  这也支持定 low（不是资金链路可利用点）。

## 9. 定级与诚实边界（为什么是 low）

- 无数据回读：502/0B 空体，零字节。
- 无可控参数分叉：路径段、query url、方法、Host 四维输入返回逐字节相同响应，
  不存在「取值生效」证据，**不主张 SSRF**。
- 无状态变更：零请求体、零写。
- 无差分即无 oracle，无法判定上游是否受请求方影响。
- 结论只到「未在 eps 路由表登记、不经过身份层、真实挂载在根级的通配 handler」。

## 10. 证伪条件（任一出现即结论不成立）

1. `/proxy/a` 返回 404/9B（与随机路径同形）⇒ 未注册；
2. 返回 401/41B 或 57B ⇒ 鉴权在位；
3. 任一维输入使状态码 / 字节数 / md5 发生变化 ⇒ 存在可控分支，需重新定性；
4. 时延落到 ≥1s 量级 ⇒ 是上游连接超时而非进程内立即失败，不能作为「已挂载」证据；
5. 同机其他端口同样返回 502/0B ⇒ 是反代/WAF 统一行为，不是该构建的路由。

## 11. 失败时的常见原因

| 现象 | 原因 / 处理 |
|---|---|
| 全路径 502/0B（含随机路径） | 打到了死掉的反代/上游，不是路由证据；先跑三档基线 |
| 全 000 / TLS EOF | 走了代理；改 `--noproxy '*'` 直连源站 IP |
| `/proxy/a` 返回 SPA 大页面 | 打到前端兜底而非 GoFrame 原生 handler；看 `Server` 头与 body 结构 |
| 长跑后判据漂移 | 每 20 发复跑一次三档基线，防 IP 级风控插话 |
| 只看到 502 但带 `Server: Caddy/nginx` | 那是外层反代的上游死亡，不是应用内通配 handler |

## 12. 检索词

GoFrame、通配 handler、根级路由、502 空体、Content-Length 0、第三态、三态判据、
eps 路由表、未登记路由、BaseAuthorityMiddleware、暴露面登记、资产画像、裁剪构建、inferred