# bmw 白标盘 LINK_MAPPING 面收口（活栈 / 判据 / 证否清单）

## 0. 结论先行
- `getInfo.json` 的 `LINK_MAPPING` 全是 **同源路由**（`/six/lobby_entry.php`、`/cl/?module=*`、`/entrance/*` 等），**不是**另一套独立第三方栈。
- 历史宿主 `bmw9899.com` / `8.216.58.205` 已彻底下线（22/80/443/8080/9900 全 filtered、ping 无回），但其**等价活栈在 `bmw110.com:9900`（146.88.161.104）**，alias 与 bmw9899 同源（`Ym13OTk5` = `bmw999`）。
- 该栈**没有独立 admin/lobby 登录页**；登录只走 SPA `/web/#/login` + `/entrance/api`（AES 信封）。
- 匿名可得：站点 alias、第三方 xray 端点、Member Center SPA、移动页接口线索 → 属低成本信息泄露，非取权面。

## 1. 前置条件
- 该族前端源站可达，且能访问**非标端口 9900**。
- 本机有系统代理/fake-ip 时必须 `curl --noproxy '*'`；域名未解析或需绕过 CF 时用 `--resolve <host>:9900:<origin_ip>`。
- 无需任何凭据。

## 2. 关键坑：Host 头必须带 `:9900`
```
# 反例：裸域名 Host → 308 自指回环，永远拿不到业务响应
curl -sk --noproxy '*' --resolve bmw110.com:9900:146.88.161.104 \
  -H 'Host: bmw110.com' https://bmw110.com:9900/six/lobby_entry.php -D-
# → HTTP 308, Location: https://bmw110.com:9900/six/lobby_entry.php, body ~108B

# 正解
curl -sk --noproxy '*' --resolve bmw110.com:9900:146.88.161.104 \
  -H 'Host: bmw110.com:9900' https://bmw110.com:9900/six/lobby_entry.php -D-
# → HTTP/2 200, 488B
#   <script>var errorMsg='系统错误，请联络客服。(68202006)';</script>
```
判据：任何路径都 308 且 `Location` 与请求 URL 相同 ⇒ Host 少了端口，**不是目标下线**。
另：`bmw110.com:443` 全路径 308 → `https://bmw110.com:9900/`（`<a href="https://bmw110.com:9900/">Permanent Redirect</a>`），顺着跟即可。

## 3. 匿名面逐条实测（hdr+body 均落盘）
| 请求（Host: bmw110.com:9900） | 响应 | 判读 |
|---|---|---|
| `GET /web/simple.php` | 200 / 4490B | `var alias = 'Ym13OTk5';` `var xrayUrl = 'https://www1211847.ats.homeward-journey.com:3637/api/info';` |
| `GET /web/` | 200 / 5013B | 同 id 的 xrayUrl 变体（`...iprhapsody.com:3637/api/info`），说明多套转发后端并存 |
| `GET /infe/mcenter/` | 200 / 2079B | `<title>Member Center</title>`，`src=/m/js/app.js?v=1` |
| `GET /m/italking` | 200 / 16321B | 移动页，`Set-Cookie: SESSION_ID=guest`，引 `/api/user/balance`、`/api/user/interest` |
| `GET /six/lobby_entry.php?platform_id=3&lang=zh-cn` | 200 / 488B | 仅回 `68202006` 缺会话错误码 |
| `GET /m/gamerelay?url=...` | 302 | `Location: /entrance/redirect/mobile/game/3`（正常转发） |

## 4. 证否清单（别再花预算）
| 请求 | 响应 | 结论 |
|---|---|---|
| `GET /cl/?module=GamblerRelay` | 403 / 7256B `<title>403 Forbidden</title>` | 匿名被拒；LINK_MAPPING 点名的模块名不是入口 |
| `GET /cl/?module=EventFiveLeague` | 403 / 7256B | 同上 |
| `GET /Member/Login` | 404 / 7256B | 无独立会员登录页 |
| `GET /infe/login/login` | 404 / 7256B | 无独立 login 子路 |
| `GET /infe/verify` | 404 / 7256B | 同上 |

⇒ **不存在"不经 admin 口令的第二取权面"**；进一步方向只能回到 `/web/#/login` + `/entrance/api` 的 SPA 登录链。

## 5. 与既有条目的关系
- 本栈 `/entrance/api` 的 AES-256-ECB 信封方法（key = MD5(页面内联 alias)）见知识库 `bmw9899-站群-entrance-api-aes-256-ecb-信封密钥来自前端明文-alias-零凭据匿名调`（id 7324），原验证在 8.216.58.205。
- **本次未验证** 该 exploit 在 146.88.161.104:9900 上是否仍可用（只确认 alias 相同、`/web/` 与 `/entrance` 路由在线）。下一步应在新宿主上用 7324 的方法换目标重测，而不是重写脚本。
- `/__bmw/` 命名空间（user-cfg / entrance/api / update-price）判型见 id 7319、7320。

## 6. 取证方式
```
curl 版本：Windows/Git Bash curl 8.x
固定参数：--noproxy '*' --resolve bmw110.com:9900:146.88.161.104 -sk
时间：2026-11-16T09:49~10:02Z
产物：/opt/artex/data/tasks/23/i3562/probes/（每发 hdr+body 分文件）
```