# fe.i6ls.com 不属于 PHP-VERSION 投毒分支部署（KB28451 跨实例自查 · 阴性）

> 归类：负面情报 —— 同一源码系的另一个部署，投毒分支不存在
> 结论强度：observed（源站直连 + 不调 session_start 的干净探针双重确认）

## 目标特征

- 秋风支付 / Epay 系，`Server: nginx`，前置腾讯 EdgeOne（响应头 `EO-LOG-UUID` / `EO-Cache-Status`），双后端 43.169.14.142 / 43.169.13.142。
- ThinkPHP 路由式部署：根级 `.php` 直连多数落统一 404 兜底页（2020B「404 - 页面不存在」），`/cashier.php`、`/user/login.php`、`/getshop.php` 全部 404 —— 故 KB28451 参考实例里的最佳探针本部署不可用。

## 阴性证据（15 发，串行 ≥3s，零 Cookie）

| 入口 | 基线 | 加 `PHP-VERSION: 70200` | 判据 |
|---|---|---|---|
| `/submit.php` | 200/1842B, md5 `1a24c151…`, 无 Set-Cookie | 200/1842B, 同一 md5, **无 Set-Cookie** | 决定性阴性（干净探针） |
| `/index.php` | 200/13975B, md5 `ae59a3aa…`, PHPSESSID `cc307bec…` | 同一 md5, PHPSESSID `2ad80b8a…` | 值不同 ⇒ 随机会话 |
| `/user/auth/sysinfo` | 403/9B, PHPSESSID `c88a4ecf…` | 403/9B, PHPSESSID `b55cda2a…` | 值不同 ⇒ 随机会话 |
| `/api.php?act=zzz91407&pid=1&key=32个0` | 200/27B `{"code":-5,"msg":"No Act!"}`, 无 cookie | 完全一致 | 与参考实例负控吻合 |

六次 PHPSESSID 观测（含 `--resolve fe.i6ls.com:443:43.169.14.142` 源站直连两次：`6c7def16…`、`3c9994c5…`）**两两互异**，证明每请求随机生成、不存在 DB 持久化的 syskey 外泄。

源站直连复测同一请求头仍无投毒行为 ⇒ 阴性**不是** EdgeOne 剥离自定义头造成的假阴性。

## 可复用方法论（比结论本身更值钱）

1. **探针入口必须先证明不调用 `session_start()`**：基线零 Cookie 且响应头无任何 Set-Cookie，才说明该页不启会话。`/index.php`、`/user/auth/sysinfo` 这类会 `session_start()` 的入口，PHP 原生 session 的 `Set-Cookie` 以 `replace=true` 语义**覆盖**注入的 `header()`，投毒分支即便存在也会被覆盖 → 天然假阴性。KB28451 参考实例选 `cashier.php`（`$nosession=true`）正是这个道理。
2. **判据必须是「跨请求/跨入口取值恒定」**，不是「32 位 hex」：现代 PHP `session.sid_length` 默认 32，原生随机会话同样是 32 位 hex。本部署 6 个值全随机，若只看位数会误判命中。
3. **CDN 前置时要源站直连复核**：自定义请求头可能在边缘层被丢弃。用 `--resolve <host>:443:<origin_ip>` 打源站，把「CDN 剥离」这个假阴性来源排除掉。
4. **同域 Referer 门**：该族 `checkRefererHost()` 使 `/user/auth/*`、`/user/account/*` 无同域 Referer 时恒回 403/9B「Forbidden」。看到 403 不要当成「页面不在」或「中间层漂移」，补 `Referer: https://fe.i6ls.com/user/` 再判。

## 未做的事（边界）

未取得 syskey，因此**没有**离线推导 `md5(syskey+trade_no+syskey)`，也**没有**对 `/api.php?act=order` 发任何订单读取请求；零第三方数据接触、零写动作、零口令尝试。

## 复现命令

```bash
UA="$ARTEX_UA"; H='https://fe.i6ls.com'
# 干净探针（不调 session_start）
curl -sS -k --noproxy '*' -A "$UA" -D b.hdr -o b.html "$H/submit.php"
curl -sS -k --noproxy '*' -A "$UA" -H 'PHP-VERSION: 70200' -D p.hdr -o p.html "$H/submit.php"
md5sum b.html p.html; grep -i '^set-cookie' b.hdr p.hdr   # 期望：同 md5，两处均无 set-cookie
# 源站直连排除 CDN 剥离
curl -sS -k --noproxy '*' --resolve fe.i6ls.com:443:43.169.14.142 \
     -A "$UA" -H 'PHP-VERSION: 70200' -D o.hdr -o o.html "$H/submit.php"
```