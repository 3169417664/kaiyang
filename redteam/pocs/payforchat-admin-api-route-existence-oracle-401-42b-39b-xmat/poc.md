# admin.payforchat.com 未认证 /api 路由存在性 oracle（42B vs 39B + x-matched-path）

## 0. 适用面与原理

- 目标形态：Next.js（App Router）/ Vercel 部署的后台站，`/api/*` 为 Route Handler；Vercel 边缘会给命中的路由回填 `x-matched-path` 响应头。
- 现象：无 Cookie 时，「路由存在且 HTTP 方法正确 → 401 + 业务文案『请先登录』(42B) + `x-matched-path`」；「路由不存在 → 401 + 兜底文案『未登录』(39B)，无 `x-matched-path`」。状态码相同，靠**体长 / 文案 / md5 / 响应头**四量分叉判定。
- 价值：零凭据、零成本测绘后台 API 攻击面；本目标据此确认后台站除 `POST /api/auth/login` 外不存在其它 `/api` 端点，与前端 chunk 静态清单互相印证。
- 边界：只回答「该路由是否存在」，42B 本身仍是 401，**不构成未授权访问**。不要拿它当越权证据。

## 1. 前置条件

1. 零账号、零 Cookie、零 Authorization。
2. 必须直连：`curl --noproxy '*'`。走代理会命中 Vercel Security Checkpoint（403 + `x-vercel-mitigated: challenge`）或 TLS 异常 → 全量假阴性。
3. 域名被边缘质询时钉源站：`--resolve <host>:443:<源站IP>`。本例实测 `216.150.1.1` 与 `216.150.16.1` 跑同一活部署，可互换。
4. 串行、≥1s/请求；每个路径至少 2 发确认稳定。

## 2. 校准对（必须先做，否则结论不可信）

```bash
H=admin.payforchat.com
IP=216.150.1.1
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
C="curl -sS -k --noproxy '*' -m 12 -A $UA --resolve $H:443:$IP"

# ① 阳性校准：真实路由（后台唯一放行端点）
$C -D /tmp/a.hdr -o /tmp/a.body -w 'code=%{http_code} size=%{size_download}\n' \
   -X POST "https://$H/api/auth/login" -H 'Content-Type: application/json' --data '{}'
md5sum /tmp/a.body; grep -i '^x-matched-path' /tmp/a.hdr
# 期望：401 / 42B / md5 115bc09e207029533f77896944f1f115
#       {"success":false,"message":"请先登录"}
#       x-matched-path: /api/auth/login

# ② 阴性校准：随机不存在路径（每次换随机段，避免缓存）
$C -D /tmp/b.hdr -o /tmp/b.body -w 'code=%{http_code} size=%{size_download}\n' \
   -X POST "https://$H/api/zz-$RANDOM$RANDOM" -H 'Content-Type: application/json' --data '{}'
md5sum /tmp/b.body; grep -ic '^x-matched-path' /tmp/b.hdr
# 期望：401 / 39B / {"success":false,"message":"未登录"} / x-matched-path 计数 0
```

两发必须落在**不同分叉**，否则说明该站不是本形态（或仍走在被改写/被质询的通道上），整轮结论作废。

## 3. 方法轴第二判据（可选，但能加固结论）

```bash
# 真实路由 + 方法不符 → 405 且仍带 x-matched-path（也证明路由存在）
$C -D - -o /dev/null "https://$H/api/auth/login"
# 期望：HTTP/2 405、x-matched-path: /api/auth/login、content-length: 0

# OPTIONS 读放行方法清单
$C -D - -o /dev/null -X OPTIONS "https://$H/api/auth/login"
# 期望：HTTP/2 204、Allow: OPTIONS, POST
# 结论：本路由只放行 POST 一条业务通道
```

注意：只发 `GET` 探 `POST`-only 路由会得到 405。若判据里只认「200/401/404」，会把真实路由误判成不存在或误判成"被拦"。**405 + x-matched-path 同样等于存在。**

## 4. 批量枚举

```bash
for p in stats users orders cdk vouchers broadcast auth/me auth/logout; do
  out=$($C -D /tmp/h -o /dev/null -w '%{http_code} %{size_download}' \
        -X POST "https://$H/api/$p" -H 'Content-Type: application/json' --data '{}')
  mp=$(grep -ci '^x-matched-path' /tmp/h)
  echo "$p  $out  xmp=$mp"
done
```

判读表：

| 现象 | 结论 |
|---|---|
| 401 / 42B / 有 x-matched-path | 路由**存在**且方法正确，鉴权在位 |
| 405 / 有 x-matched-path + Allow | 路由**存在**，方法不符（看 Allow 取正确方法） |
| 204 / Allow | 该路径有预检处理，Allow 列出放行方法 |
| 401 / 39B / 无 x-matched-path | 路由**不存在**（落到兜底鉴权） |
| 3xx / 200 / HTML | 落到前端页面回退，不是 API 路由，按不存在处理 |

## 5. 本目标实测结果（2026-11-11 05:35~05:50 UTC）

- `POST /api/auth/login`（body `{}`，无 Cookie）→ 401、42B、`{"success":false,"message":"请先登录"}`、`x-matched-path: /api/auth/login`；多轮 + 跨脚本（matrix.py / oracle.py）共 8 次以上 md5 恒为 `115bc09e207029533f77896944f1f115`。
- `POST /api/zz-76901`、`POST /api/zz-76901b` → 401、39B、`{"success":false,"message":"未登录"}`、无 `x-matched-path`。
- `GET /api/auth/login` → 405 + `x-matched-path` + `content-length: 0`；`OPTIONS` → 204 + `Allow: OPTIONS, POST`。
- 候选面 `stats / users / orders / cdk / vouchers / broadcast / auth/me` 各 1 发全部 401/39B（与随机路径同形）。
- 结论：后台站对外仅暴露 `POST /api/auth/login` 一个 `/api` 端点；与前端 chunk 静态提取的路由清单一致。

## 6. 常见失败原因（按出现频率排序）

1. **走了代理**：拿到 403 + 挑战页或 TLS 000，误判"无路由"。必须 `--noproxy '*'`；python 侧用 `requests.Session()` + `trust_env=False` 并清空 `http_proxy/https_proxy/all_proxy`。
2. **没钉源站**：主域被 Vercel Security Checkpoint 挡住，所有路径同为 403/24.7KB，看不出分叉。用 `--resolve` 换源站 IP，或换同 deployment 的默认域。
3. **只打一发不校准**：无法排除"全站统一 401"。必须先跑阳性 + 阴性校准对。
4. **只看状态码**：真实与不存在都是 401，按状态码判定必然漏报。必须比体长 / md5 / 文案 / `x-matched-path`。
5. **体长比错**：`Content-Length` 与 `size_download` 在压缩/分块下可能不一致；统一用 `-o file` + `wc -c` / `md5sum` 落盘比对，别用肉眼。
6. **用 GET 探 POST-only 路由**：得到 405 就以为不存在。405 + `x-matched-path` 是存在。
7. **目标换部署**：源站 IP 与响应体随构建变化，md5/体长基线要现测现用，不要抄死值。

## 7. 复用清单

- [ ] 零 Cookie、`--noproxy '*'`、必要时 `--resolve` 钉源站
- [ ] 阳性校准（任一已知真实路由）+ 阴性校准（随机路径）
- [ ] 记录四量：状态码 / 体长 / md5 / 是否带 x-matched-path
- [ ] 方法轴补判：GET 看 405、OPTIONS 看 Allow
- [ ] 批量候选路径，每路径 2 发
- [ ] 结论只写"路由存在性"，不写"未授权访问"