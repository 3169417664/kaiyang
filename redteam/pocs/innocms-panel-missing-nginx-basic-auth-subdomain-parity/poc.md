# InnoCMS 后台 /panel 缺失 nginx Basic Auth：子站与主站保护层不一致的判定方法

## 缺陷一句话

同一产品（InnoCMS / Laravel 11）主站 `www.<root>` 的 `/panel` 被 nginx `Basic realm="Restricted"`
保护，而子站 `razer.<root>` 的同路径**没有这一层**：匿名 200 拿到后台登录页（含 CSRF token），
后台业务路由 302→/panel/login 全部存在。**影响边界只到"后台入口暴露"，没有登录成功、没有代码执行。**

## 前置

- 零凭据、零 Cookie；能直连源站（`curl --noproxy '*' --path-as-is --resolve <host>:443:<origin_ip>`）。
- 需要"同产品另一站点"做**正控**，否则无法证明"本该有保护"而非"该产品本就不加保护"。
  正控站一般就是主站 www / 或同站群的其它白标。

## 四步判定（每步都必须是可对照的三态，不能只看一个 200）

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
SUB=razer.<root>;   SUB_IP=<origin_ip>
WWW=www.<root>
C="curl -sk --noproxy '*' --path-as-is -A $UA"

# 1) 主判据：子站后台登录页匿名可取
$C --resolve $SUB:443:$SUB_IP -D - -o sub_login.html "https://$SUB/panel/login" -w '\n[%{http_code} %{size_download}]\n'
```

命中判据（实测形状）：`HTTP/2 200`、约 **2331B**、`content-type: text/html; charset=UTF-8`、
**响应头里没有任何 `www-authenticate`**；body 含
`<title>InnoCMS 后台管理</title>`、
`<form action="https://<host>/panel/login" method="post">`、
`<input type="hidden" name="_token" value="<40 位 CSRF>"`、`name="email"`、`name="password"`，
并下发 `set-cookie: XSRF-TOKEN` / `innocms_session`（Laravel 加密 cookie）。

```bash
# 2) 正控：同产品主站同路径必须被保护（否则本结论不成立）
$C -D - -o /dev/null "https://$WWW/panel"       -w '\n[%{http_code} %{size_download}]\n'
$C -D - -o /dev/null "https://$WWW/panel/login" -w '\n[%{http_code} %{size_download}]\n'
```

命中判据：`HTTP/2 401`、约 **574B**、`www-authenticate: Basic realm="Restricted"`、
body 为 nginx 自带 `<html><head><title>401 Authorization Required</title></head>...<center>nginx</center>`。
两条都 401 才算正控成立。

```bash
# 3) 证明后台路由真实存在（不是静态假页），只是被 auth 中间件挡回登录页
for p in /panel /panel/ /panel/pages /panel/pages/1/edit /panel/settings /panel/logout; do
  printf '%-22s %s\n' "$p" "$($C --resolve $SUB:443:$SUB_IP -o /dev/null -w '%{http_code} %{size_download} redirect=%{redirect_url}' "https://$SUB$p")"
done
for p in /panel/dashboard /panel/home /panel/media /panel/users; do   # 阴性对照：不存在的路由
  printf 'ctl %-18s %s\n' "$p" "$($C --resolve $SUB:443:$SUB_IP -o /dev/null -w '%{http_code} %{size_download}' "https://$SUB$p")"
done
```

判据：真实路由全部 `302 / 394B / location: https://<host>/panel/login`；
不存在的路由走 nginx 原生 `404 / 548B`。**302 与 404 的二分是"路由存在性 oracle"**，
不能只凭 302 就断言路由存在（要同时有 404 的阴性对照，否则可能是全站兜底跳转）。

```bash
# 4) 路径变形不扩大影响面（限定结论边界）
for p in '/Panel/' '/panel%2f' '/panel%2f/' '/panel/./' '/panel/../panel/' '/panel/index.php'; do
  printf '%-18s %s\n' "$p" "$($C --resolve $SUB:443:$SUB_IP -o /dev/null -w '%{http_code} %{size_download}' "https://$SUB$p")"
done
```

实测全部 `404 / 548B`（nginx）⇒ 子站不需要绕过（本就没加 Basic Auth），
主站侧也不存在这类绕过空间。**`--path-as-is` 必加**，否则客户端会把 `%2f`/`../` 自己归一化掉。

## 登录成功面的实测边界（不要越界陈述）

- `POST /panel/login` 对任意格式合法的邮箱一律 `HTTP 500`（约 6609B；`Accept: application/json`
  时 33B `{"message":"Server Error"}`），对空邮箱/非邮箱格式回 302。
- 500 后 `GET /panel` 仍 302→login ⇒ **未取得后台会话**。500 不含堆栈与路径，故不单独按信息泄露上报。
- 因此本条交付的是"后台入口暴露 + 路由表确认"，不是认证绕过、不是 RCE。
  若要继续，主线是口令面（自注册/泄露凭据）或 CVE-2024-7899 类面板漏洞，但必须先有会话。

## 失败/误判的常见原因

| 现象 | 原因 | 处置 |
|---|---|---|
| 子站也回 401 | 该子站其实配了 Basic Auth | 换子站，或本结论不成立（证伪条件之一） |
| 子站 200 但字节数与主站首页一致 | 落到前端 SPA 兜底，不是后台 | 看 body 是否含 InnoCMS 标题与 `_token`；用 `/panel/dashboard` 的 404 做对照 |
| `/panel/*` 全回 302 到登录页但 `/panel/zzz` 也 302 | 全站兜底跳转，不是路由 oracle | 必须找到会 404 的对照路径，否则不能断言路由存在 |
| 路径变形探测全 200 | 客户端把 `%2f`、`../` 归一化了 | 加 `--path-as-is` |
| 响应被改写 / 000 / TLS EOF | 走了本地或平台代理 | 加 `--noproxy '*'`，必要时 `--resolve` 钉源站 |

## 修复面

子站 vhost 补齐与主站一致的 `location ^~ /panel { auth_basic "Restricted"; auth_basic_user_file ...; }`；
把"后台前缀必须挂 Basic Auth / IP 白名单"写进部署模板并做多站点一致性巡检
（同一产品多白标是最容易漏的一类）。