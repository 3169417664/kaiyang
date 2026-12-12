# SPA 前端 Cookie 令牌属性缺失 → 明文外发 / 同名覆写（会话固定面）

## 判决目标（四个条件全部成立才算）

| # | 条件 | 取证方式 |
|---|------|----------|
| 1 | 会话令牌由**前端 JS** 写入 document.cookie（非服务端 Set-Cookie） | 静态 chunk 里找到 `setToken(...){ ... d.set("Token", t) }` |
| 2 | 写入时未传 Secure / SameSite（底层库也无默认值） | `defaultOptions={path:"/"}` + vendor 里 js-cookie 的 set 只序列化传入 attributes |
| 3 | 同 host 存在 http:// 明文面且不跳转 | `curl --noproxy '*' -I http://<TARGET>/` → 200、无 301/308 |
| 4 | 全站无 HSTS | 响应头无 `Strict-Transport-Security` |

任一条不成立：降级为「配置不规范」（positive 但要写清边界），或标 negative。

## 静态取证（实例：buy.pangu-bank.com，hash 会变，务必现取）

```bash
T=https://buy.pangu-bank.com
curl -sS "$T/" -o index.html
grep -oE '/static/js/[A-Za-z0-9_.-]+\.js' index.html

# 业务主包：令牌写入点 + 存储类默认属性
curl -sS "$T/static/js/index-DVHMK8Ty.js" | grep -oE \
  'defaultOptions=\{[^}]*\}|setPrefix\("[^"]*"\)|setToken\(t=""\)\{[^}]*\}'
# 实测命中：
#   defaultOptions={path:"/"}
#   setPrefix("card-sale_production_")
#   setToken(t=""){this.token=t,d.set("Token",t)}     ← 调用点未追加 secure/sameSite

# 底层库：vendor 里的 js-cookie set 实现
curl -sS "$T/static/js/vendor-Pa3qno5m.js" | grep -oE \
  'for\(var a in r\)[^;]*;[^;]*document\.cookie=[^;]*'
# 实测命中：
#   for(var a in r)r[a]&&(i+="; "+a,...);return document.cookie=e+"="+t.write(o,e)+i
#   → 只拼调用方传入的 attributes，无隐式 Secure/SameSite 兜底
```

推论：最终 `document.cookie` 串就是

```
card-sale_production_Token=<v>; path=/
```

无 `Secure`、无 `SameSite`、无 `Domain`、无 `Expires`、无 `HttpOnly`（由 JS 写入即证明非 HttpOnly）。

## 序列化复现（不依赖浏览器）

```python
attrs = {"path": "/"}
name, val = "card-sale_production_Token", "TESTVAL"
s = f"{name}={val}" + "".join(f"; {k}={v}" for k, v in attrs.items())
print(s)
# card-sale_production_Token=TESTVAL; path=/
```

## 明文面取证

```bash
curl --noproxy '*' -sS -D - -o /dev/null http://buy.pangu-bank.com/
# HTTP/1.1 200 OK   （无 Location / 301 / 308，无 Strict-Transport-Security）
```

注意：走平台代理会拿到代理/网关页，必须 `--noproxy '*'`，否则假阴性/假阳性都可能。

## 影响链（分档写，别越级）

- **确定**：无 Secure ⇒ 任何 `http://<same-host>/...` 请求都会把该令牌放在 `Cookie:` 头里明文外发；on-path 者可读。
- **确定**：无 SameSite ⇒ 跨站请求（含跨站表单、跨站 fetch 在无 SameSite 时按浏览器旧默认行为）携带该 Cookie，CSRF 面不受限。
- **确定**：非 HttpOnly ⇒ 同源任一脚本（含被注入的第三方 JS、`document.cookie` 直写）可覆写。
- **确定（协议语义）**：Cookie 作用域按 host 匹配，**不含 scheme**，故 `http://<host>` origin 写入的 `path=/` 同名 Cookie 与 `https://<host>` 共享同一 jar。
- **潜在（需浏览器实测）**：在 `http://<host>` 页面执行
  `document.cookie="<prefix>Token=PLANT; path=/"`，随后访问 `https://<host>` 读 `document.cookie`，若出现 `PLANT` 即会话固定/令牌伪造实锤。若为 `SameSite=None; Secure` 之外的写法则可能被浏览器丢弃，需实测确认。

## 与相邻面的区分

- 本面是**凭据原语**（会话令牌的存储与外发），不是支付参数面（如购卡金额/收款地址可篡改），两者独立，别混成一条。
- 若令牌是服务端 `Set-Cookie` 下发，则属另一类条目（服务端属性缺失），取证改为直接看响应头，不要套本模板。

## 修复建议

服务端 `Set-Cookie: ...; Secure; HttpOnly; SameSite=Lax`（或前端写入时显式 `{secure:true, sameSite:'lax'}`，但仍拿不到 HttpOnly，最好改服务端下发）；80 端口 301/308 到 https 并下发 `Strict-Transport-Security: max-age=31536000; includeSubDomains`；会话令牌绑定设备指纹并缩短有效期以压缩固定窗口。
