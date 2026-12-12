# AWS ALB :80 默认 HTTP→HTTPS 跳转：Location 由请求 Host 头拼装 → 开放重定向

## 一句话
ALB 的 80 端口 listener 用默认动作「Redirect to HTTPS」时，目标地址是变量模板
`https://#{host}:443/#{path}?#{query}`，其中 `#{host}` 取请求的 Host 头、**无白名单校验**。
改一个 Host 头，就能让受信任域名的 80 端口 301 到任意外部站点。

## 指纹（先认中间件，别认应用）
- `Server: awselb/2.0`
- 80 端口任意路径均 301，`Content-Length` 固定（默认动作模板产物，常见 134）
- `Location: https://<请求Host>:443/<path>` —— 结尾显式带 `:443` 是该模板的标志性特征

## 前置条件
1. 目标的 80 端口可直接访问（无 CloudFront/WAF 在边缘重写 Host）
2. 该 vhost 落到 listener 的 **default action**（规则里若加了 Host 条件则不成立）
3. 无需任何凭据、cookie、登录、交互

## 复现

```bash
# 0) 环境纪律：本地若有代理/TUN，先关掉，或改走真实外部出口。
#    本地 HTTP 代理会按 Host 分流，可能伪造出「Host 命中源站」的假象。

# 1) 基线：确认 80 口是 ALB 跳转
curl.exe -s -D - -o NUL -H "Host: <REAL_HOST>" http://<ALB_HOST>/
# HTTP/1.1 301 Moved Permanently
# Server: awselb/2.0
# Content-Length: 134
# Location: https://<REAL_HOST>:443/

# 2) 攻击发：只把 Host 换成任意外部域
curl.exe -s -D - -o NUL -H "Host: evil.example.com" http://<ALB_HOST>/
# HTTP/1.1 301 Moved Permanently
# Server: awselb/2.0
# Content-Length: 134
# Location: https://evil.example.com:443/

# 3) 反向对照：同 ALB 的兄弟 vhost 各打一发
curl.exe -s -D - -o NUL -H "Host: evil.example.com" http://<SIBLING_ALB_HOST>/
# 预期两种结果：
#   a) 同上 301 + Location 含 evil.example.com  → 命中
#   b) 503 / 10B / 无 Location                 → 该 vhost 规则带 Host 匹配，不成立
```

## 判据（三条同时成立才算）
1. 响应对 `Server: awselb/2.0`；
2. 基线与注入发的**状态码 + Content-Length 完全一致**，差异只在 Location 的 host 段；
3. 反向对照里至少有一个 vhost 返回 503/无 Location —— 证明是"默认动作兜底"而不是全族一致的空响应。

## 影响与定级
- 低危（CVSS 约 4.3）：无凭据、单请求、不改状态。
- 实际价值在于**原语**而非直接危害：受信任品牌域 → 任意站的可点击链接，
  可用于钓鱼落地、绕过只校验初始域名/Referer 的 SSO 回跳与 URL 白名单、
  以及给 OAuth/邮件链接类攻击提供可信的第一跳。
- 报告时务必给出「受信任域名的 80 口 URL + 可控 Host」的完整可点链接，否则评审容易判为无影响。

## 与相似手法的区分
| 载体 | 指纹 | 判定要点 |
|---|---|---|
| AWS ALB 默认 redirect | `Server: awselb/2.0`，Location 常带 `:443` | 本条 |
| nginx 默认 server 块 `return 301 https://$host$request_uri` | `Server: nginx` | 无 `:443`，80 口任意 Host 都吃 |
| IIS/ARR + ASP.NET 302 挑战页 | `Server: Microsoft-IIS/10.0`，Location 指向登录页 | 反射发生在应用层 302，非 listener 层 |

## 修复建议（写给防守方）
- 80 listener 的 redirect 动作改用固定域名（或 `#{host}` 前加 Host 白名单规则 / listener 规则按域名拆分）；
- 或直接让 80 端口返回 301 到配置好的规范域名，不要回显请求 Host。