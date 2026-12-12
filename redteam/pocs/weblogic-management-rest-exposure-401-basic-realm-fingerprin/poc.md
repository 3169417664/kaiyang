# Oracle WebLogic REST 管理面公网直通 —— 指纹与暴露面判定

## 结论定位
被测门户域名 `<TARGET_HOST>` 的 `/management/weblogic/latest/*` 未被边缘过滤，直接由源站
Oracle WebLogic Server 应答 401；仅证明**管理面暴露**（攻击面），不代表可登录、可控制。

## 观察到的原始报文（基线，供复测比对）

```
GET /management/weblogic/latest/serverRuntime HTTP/1.1
Host: <TARGET_HOST>
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36
Accept: */*
```

```
HTTP/1.1 401 Unauthorized
Content-Type: text/html; charset=UTF-8
Transfer-Encoding: chunked
Connection: keep-alive
WWW-Authenticate: Basic realm="weblogic"
X-Content-Type-Options: nosniff
X-Frame-Options: DENY
Set-Cookie: TS01469ef1=<REDACTED>; Path=/; Domain=.<TARGET_DOMAIN>
Set-Cookie: __cf_bm=<REDACTED>; HttpOnly; SameSite=None; Partitioned; Secure; Path=/; Domain=<TARGET_DOMAIN>
cf-cache-status: DYNAMIC
Server: cloudflare
```

正文（2582 字节，WLS 标准错误页头）：

```html
<!DOCTYPE HTML PUBLIC "-//W3C//DTD HTML 4.0 Draft//EN">
<HTML>
<HEAD>
<TITLE>Error 401--Unauthorized</TITLE>
</HEAD>
...
<H2>Error 401--Unauthorized</H2>
...
<H3>From RFC 2068 <i>Hypertext Transfer Protocol -- HTTP/1.1</i>:</H3>
<H4>10.4.2 401 Unauthorized</H4>
```

同型复核：

| 路径 | 结果 |
|---|---|
| /management/weblogic/latest/serverRuntime | 401 / 2582B / Basic realm="weblogic" |
| /management/weblogic/latest/version | 401 / 2582B / 同上 |
| /management/weblogic/latest/domainRuntime | 401 / 2582B / 同上 |
| /console/login/LoginForm.jsp（阴性对照） | 404 / 1328B，门户错误页跳 `/pbb/erro/erros.jsp?erro=404` |

## 判据（必须三条同时成立）
1. 401 Unauthorized；
2. `WWW-Authenticate: Basic realm="weblogic"`；
3. 正文为 `Error 401--Unauthorized` 的 WLS 特征 HTML（本例 2582B）。

仅凭「401」不能定性 —— 大量反向代理/网关对任意路径都回 401。**realm 值 + 正文字节数 + 同族多路径一致 + console 路径行为差异**四条合起来才能确认是 WLS 管理 REST 直通。

## 链路推导
- `Server: cloudflare` + `cf-cache-status: DYNAMIC` → CF 未缓存、动态回源；
- `TS01469ef1` cookie 是 F5 BIG-IP 的持久化 cookie → 源站前有 F5；
- 故放行发生在 CF/F5 的路径策略层，而不是源站裸奔，修复点应落在边缘 ACL 而非 WLS 本身。

## 边界（不要越界写结论）
- 未做任何口令猜测、未发现认证绕过、未取得任何管理数据；
- 定级 low（暴露面），报告措辞用「管理接口外曝 + 认证挑战可达」；
- 升级需另行授权：默认口令小字典（注意 WLS 账户锁定）、按版本核对管理 REST 认证绕过、
  同域 7001/7002/9002 管理端口直连探测。

## 复现命令（可直接改 host 执行）

```bash
T=https://<TARGET_HOST>
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# 1) 定性
curl -sk --noproxy '*' -D h.txt -o b.txt -A "$UA" -H 'Accept: */*' \
  "$T/management/weblogic/latest/serverRuntime"
head -15 h.txt; wc -c b.txt

# 2) 同族
for p in serverRuntime version domainRuntime serverConfig; do
  curl -sk --noproxy '*' -o /dev/null -w "$p %{http_code} %{size_download}\n" \
    -A "$UA" "$T/management/weblogic/latest/$p"
  sleep 3
done

# 3) 阴性对照
curl -sk --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' \
  -A "$UA" "$T/console/login/LoginForm.jsp"

# 4) 若边缘对 /management 直接 403/404，试前缀变体
for pre in /management/weblogic/latest /management/weblogic/12.2.1.4 /wls-management/management/weblogic/latest; do
  curl -sk --noproxy '*' -o /dev/null -w "$pre %{http_code} %{size_download}\n" -A "$UA" "$T$pre/version"
  sleep 3
done
```

## 常见假阴性
- 忘 `--noproxy '*'`：拿到代理页（固定长度 HTML），看起来像「路径不存在」；
- 加 `-L`：被 CF 挑战/门户 302 带走，看不到 401；
- 请求过密：CF 返回挑战页（JS/HTML），不是 401；
- 只打一条路径：单条反代规则可能误报，必须同族 ≥2 条 + 阴性对照。