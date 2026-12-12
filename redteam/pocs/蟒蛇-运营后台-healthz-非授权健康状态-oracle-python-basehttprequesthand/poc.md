# 蟒蛇·运营后台 /healthz 健康状态 oracle + BaseHTTPRequestHandler 指纹 + 鉴权绕过阴性清单

## 背景
Cloudflare 源站 IP 上默认 vhost（Host 头 = IP）暴露一个自研单密码运营面板「蟒蛇·运营后台」（集中查看机器人运行、账单与授权状态），后端为 Python 标准库 BaseHTTPRequestHandler（nginx 反代）。非成熟产品 → 无面板名可查、无已知 CVE 可套。登录后路由（/keys /dashboard /orders /stats /api 等 30+ 路径）。

## 前置条件
- 可直连源站 43.160.196.234:443（Host 头填 IP，非业务域名）
- curl / openssl 即可，无需代理

## 复现步骤

### 1) /healthz 未授权健康状态 oracle
```
curl -sk https://43.160.196.234/healthz -H 'Host: 43.160.196.234'
```
判据：无任何认证返回 `HTTP/2 503`，content-type: text/plain; charset=utf-8，body=`degraded`。
- 说明某依赖/上游 Bot 处于异常态；可作为存活 oracle（503 vs 200/timeout）与变更 oracle（状态翻转提示后端修复/重启）。
- 若返回 200 + `ok`，oracle 依然成立，只是当前健康。

### 2) 指纹：Python BaseHTTPRequestHandler
```
curl -sk -I https://43.160.196.234/stats -H 'Host: 43.160.196.234'
```
判据：`HTTP/1.1 501 Unsupported method ('HEAD')`，482B text/html;charset=utf-8 错误页 —— Python http.server 系特征（OPTIONS/HEAD/PUT 均同样 501）。全站服务端渲染、无 JS/静态资源、CSP default-src 'self'。
推论：无成熟面板指纹 → 不必再花时间套面板 CVE；打法只能走弱口令/会话伪造/上游依赖。

### 3) 登录后路由鉴权绕过（全部阴性，别重复走）
| 路线 | 结果 |
|---|---|
| 伪造 Cookie 8 种（session=1 / auth=1 / logged_in=true / admin=true / token=1 / sid=1 等）打 /stats | 全部 303 → /login |
| 路径变体 /Stats //stats /./stats /%73tats /stats?x=1 | 全 303 |
| 路径穿越 ../..%2f | nginx 400（反代拦截） |
| 方法替换 HEAD/OPTIONS | 501 |
| password 字段 SQL/sleep/模板/反引号 6 种注入 | 同长 14017B「密码不正确」，耗时 1.5-3.5s 为基线抖动，无真分叉 |
| 30+ 隐藏路径（/admin /logs /config /env /callback /webhook /internal /license 等） | 全 303 → /login，无独立 404 面 |

### 4) 后续可用方向（本 finding 之外）
- 默认 vhost 无验证码、无限速 → 单密码面板可走弱口令爆破（见同靶标源站 IP 条目）。
- 证伪条件：若存在有效 session cookie 格式可直达 /stats，则"无绕过"结论不成立——拿到任何一次成功登录响应时提取真实 cookie 结构回测。

## 失败常见原因
- 用业务域名做 Host → 被按 Host 过滤，拿不到默认 vhost 面板
- 走 Cloudflare 而非直连源站 → /healthz 可能在 CF 边缘不可达或行为不同
- 代理未关 → 记录代理可能改写响应，先 unset 代理环境变量