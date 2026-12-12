# 同一 Spring 构建的第二公网 HTTPS 入口 + 同 vhost 的 GoFrame 前缀分流

## 0. 结论一句话
非标端口 `IP:8400` 上的自研代充/会员站，在标准 443 + 品牌域名下另有一份**逐字节相同**的 Spring 构建；同 vhost 的 Caddy 还把三个前缀分流到一套独立的 GoFrame 上游。只封 `IP:8400` 覆盖不到这条入口。

## 1. 前置条件
- 零账号 / 零 Cookie / 零 Authorization，全部只读 GET
- `curl --noproxy '*'` 直连；`--resolve <host>:443:<origin_ip>` 钉住源站
- 串行间隔 ≥3s；不要用平台 mitm 代理（会改写 body 或 TLS EOF → 假阴性）

## 2. 复现命令

```bash
HOST=ai.<brand-domain>; IP=<ORIGIN_IP>; PORT=8400
C="curl -sS -k --noproxy '*' --resolve $HOST:443:$IP -m 15"

# ① 同构建：匿名接口两侧 md5
$C "https://$HOST/client-api/getme" -o a443.bin -w '[443] %{http_code} %{size_download}B\n'; md5sum a443.bin
curl -sS --noproxy '*' "http://$IP:$PORT/client-api/getme" -o a8400.bin -w '[8400] %{http_code} %{size_download}B\n'; md5sum a8400.bin

# ② 同站点配置（97 键）
$C "https://$HOST/client-api/site/config" -o cfg443.json
curl -sS --noproxy '*' "http://$IP:$PORT/client-api/site/config" -o cfg8400.json
md5sum cfg443.json cfg8400.json

# ③ 同一前端产物（bundle 文件名必须一致）
$C "https://$HOST/" -D - -o /dev/null          # 期望 302 → /list
$C "https://$HOST/list/" -o l443.html
curl -sS --noproxy '*' "http://$IP:$PORT/list/" -o l8400.html
md5sum l443.html l8400.html

# ④ 分流前缀探针（判据是响应头 Server + 默认 404 体，不是状态码）
$C -D - "https://$HOST/admin-api/info"  -o admin.out;  cat admin.out
$C -D - "https://$HOST/manage-api/info" -o manage.out; cat manage.out
$C -D - "https://$HOST/expander-api/images/<known>.png" -o /dev/null -w '%{http_code} %{size_download}\n'

# ⑤ 阴性对照：Spring 侧未注册路径应回带 path 的 JSON 404
$C "https://$HOST/client-api/zzrand$RANDOM"
```

## 3. 判据（实测值）
| 探针 | 期望响应 | 说明 |
|---|---|---|
| `GET /client-api/getme`（无凭据） | `200 / 62B` `{"code":401,"msg":"Token为空，请重新登录","data":null}`，md5 `850b8a8be05325acae579f87898d2969` | 与 `IP:8400` 直连逐字节相同 |
| `GET /client-api/site/config` | `200 / 2627B`，md5 `cb15d4fd142144765895ee7ea963acd3`，97 键（`threshold="20"`、`enableSiteShop="true"`、`showPaymentHistory="true"`） | 同一站点配置/同一库 |
| `GET /` | `302 Location: /list` | — |
| `GET /list/` | `200 / 1255B`，md5 `741ce14dca0656a4fb32b958b84d4fab`，引用 `/app/assets/index-BPbStCUn.js` | 同一前端构建（排除「同框架不同实例」） |
| `GET /client-api/zzrand<rand>` | `404 / 111B` Spring 原生 `{"timestamp":...,"status":404,"error":"Not Found","path":"/client-api/zzrand..."}` | 证明该前缀回源到 Spring |
| `GET /admin-api/info`、`/manage-api/info` | `404 / 9B` `text/plain` `Not Found`，md5 `9d1ead73e678fa2f51a70a933b0bf017`，**双 `Server: Caddy` + `Server: GoFrame HTTP Server`** | 已被 Caddy 分流到**另一套独立 GoFrame 上游**，且这两个名字未在该服务注册 |
| `GET /expander-api/images/<known>.png` | 曾 `200` 可取（静态端点） | 证明 `/expander-api` 前缀真实挂在该 GoFrame 服务 |

## 4. 影响与边界
- 影响：只对 `IP:8400` 做端口级封禁/来源白名单/审计，**完全不覆盖** `ai.<brand>.vip:443` 这条标准端口 + 有效证书 + 品牌域名的入口；该入口下的匿名能力（建号、上传、提现等）与 8400 等价。
- 新面：`/admin-api`、`/manage-api`、`/expander-api` 背后是一套此前未被测绘的 GoFrame 服务（与 8400 Spring 不同技术栈、不同进程）。
- 边界：本次仅发两发未注册路径的默认 404，**未取得任何数据**，故只报「第二入口 + 双后端分流 + 已否证两个前缀」，不主张鉴权绕过或数据泄露。`/expander-api` 下具体注册了什么路由仍需另做枚举。

## 5. 失败时的常见原因
1. 未 `--resolve`：DNS 可能指向别的节点或 CDN，得到「不可达/DNS 失败」的假阴性。
2. 走了本机/平台代理：body 被改写或 TLS EOF。必须 `--noproxy '*'`。
3. 只比状态码或标题：必须比 **size + md5**；框架相同的不同实例会出现同状态码同标题但体积不同的情况。
4. 只测 `IP:8400` 就下「无第二入口」结论：域名入口需单独枚举（证书 SAN / 历史解析 / 前端 bundle 里的域名常量）。
5. 把 GoFrame 的 9B 默认 404 当成「路径不存在」：它只说明**该名字**未注册，不代表前缀不存在——`/expander-api` 的静态件可 200 就是反例。

## 6. 证伪条件
若 443 侧与 8400 侧同路径响应的 size/md5 不一致，或 `/list/` bundle 文件名不同 —— 则不是同一构建，本条不成立。实测三项（getme/site config/list）全部逐字节一致。