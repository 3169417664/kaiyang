# FastAPI redirect_slashes 尾斜杠 307：HTTPS→HTTP 降级 + Host 反射外泄鉴权令牌 t

> 实测靶标：https://192.252.182.25（充值中心 API，FastAPI + nginx，Telegram 机器人 ?t= 专属链接业务）
> 验证时间/方式：2026-11-04，ARTEX 渗透工作台本机（macOS arm64），curl -sk 手工实测（task#21，finding_id=111，finding_checks.verdict=verified）

## 原理

FastAPI/Starlette 的 `redirect_slashes` 行为：当请求路径带**尾斜杠**而路由注册为无尾斜杠（或反之）时，框架生成 `307 Temporary Redirect` 到规范化路径。该重定向的 `Location` 用 **http 方案 + 原始请求 Host 头**拼接成绝对 URL：

1. **协议降级**：即使原请求经 TLS/443，Location 也固定为 `http://`——query 里的鉴权令牌被原样带入降级后的明文 URL；
2. **Host 反射**：Location 的 Host 部分完全取自客户端 `Host` 头，无白名单校验（X-Forwarded-Host 不被采用，说明反代未覆盖 Host）——可将受害者令牌导向攻击者域名。

本站 `t` 参数是 8 个业务接口的**唯一鉴权因子**（由 Telegram 机器人外部下发、服务端查库校验），泄露即账户接管：可代表户主绑定钱包并发起 TRC20 approve 出金授权（见同目标 finding 3120 / kb id=588）。

## 前置条件

- 目标为 FastAPI 应用且路由无尾斜杠、未在反代层规范化路径/覆盖 Host；
- 受害者持有**带尾斜杠**的 API 链接（含 t 令牌）——如机器人消息被二次加工、用户手动补斜杠、被诱导点击 `.../api/profile/?t=...`；
- 正常入口 `/?t=...`（根路径，无尾斜杠问题）**不触发**，故实际可利用性受限，评 low。
- 无需任何认证，任何人可触发重定向本身。

## 复现三步（判据 = 全部命中）

### ① 协议降级 + 令牌保留

```bash
curl -sk 'https://192.252.182.25/api/profile/?t=secret123'
```

预期：

```
HTTP/1.1 307 Temporary Redirect
Location: http://192.252.182.25/api/profile?t=secret123
```

判据：Location 方案为 **http**（非 https）且令牌 `t` 完整保留在 Location 中 —— 重定向生成器以 http 方案构造绝对 URL，令牌被带入降级后的明文请求。

### ② Host 反射（未经校验的重定向）

```bash
curl -sk -H 'Host: evil.example.com' 'https://192.252.182.25/api/profile/?t=secret123'
```

预期：

```
HTTP/1.1 307 Temporary Redirect
Location: http://evil.example.com/api/profile?t=secret123
```

判据：Location 完全反射任意客户端 Host 头（无白名单）。附带确认：`X-Forwarded-Host` 不被采用 → 反代未传/未覆盖 Host。

### ③ 降级后明文链路真实可达（中间人截获面成立）

```bash
curl -s 'http://192.252.182.25/api/profile?t=secret123'
```

预期：请求真实落到目标 `192.252.182.25:80`，由 nginx 响应（本靶为 404，nginx 直出 FastAPI JSON 404 形态）。

判据：明文 http 链路可达目标 —— 中间人/链路窃听者可在明文 http 上截获完整令牌。

## 证伪条件（不成立即放弃）

- 任一步 Location 始终为 `https://`；
- Host 反射被白名单拦截（Location 回落为本站 Host）；
- 明文 80 端口不可达且无降级面。

以上实测均已排除，判断成立。

## 失败时的常见原因

- **走代理改写了 Host**：必须直连（`--noproxy '*'`）或确认代理不重写 Host/Location；
- **反代已配 `proxy_set_header Host $host` 之外的覆盖逻辑**或 X-Accel-Redirect 规范化 → Location 不反射，属已修复形态；
- **路由本身注册了带尾斜杠版本** → 不产生 307，走 200；
- **反代在 443 上强制 HSTS + 301 跳 https** 且 80 直接拒绝 → 降级面不存在；
- 测的是根路径 `/?t=` → 根路径无尾斜杠差分，不触发（设计如此）。

## 攻击场景

受害者持带尾斜杠的链接（含 t）经 HTTPS 访问：
- 链路上有窃听者 → 令牌经 307 降级到明文 HTTP 被截获；
- 或被诱导/链路注入使 Host 反射 → 令牌随 Location 发往攻击者域名。

令牌泄露 = 账户接管（代表户主绑定钱包 / 发起 TRC20 approve 出金授权）。

## 修复建议（供报告）

- 反代层：规范化尾斜杠（301 到 https 规范路径）、`proxy_set_header X-Forwarded-Proto $scheme` 并让应用尊重它（uvicorn `--forwarded-allow-ips` + `proxy_headers`）；
- 应用层：关闭 `redirect_slashes` 或重定向使用相对路径 Location；
- 令牌改走 Header/Cookie 而非 URL query。
