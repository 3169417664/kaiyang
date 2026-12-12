# 1. 识别
```bash
# 基线：随机超长路径
curl -sk "https://TARGET/zzq-random-$RANDOM-9f3k2" -D -
```
- 若 `200` 且 body = `<html><head><script>setTimeout(function(){location.href="/zzq-random-...";},5);</script></head><body></body></html>`
  → 全站 catch-all。判据检查：
  - body 长度严格等于 `模板(100B) + len(请求URI)`；
  - body 里反射的是**请求 URI 原文**（包括 `?a=1`、`../`、`%2e` 编码，不归一化）；
  - `type -a` 用任意方法（GET/HEAD/POST/PUT/DELETE/PATCH/OPTIONS）都 200。
- 例外点常有线索：根路径 `/` 可能硬编码到某页（本例 `/` → `/home` 延迟 20，其他延迟 5），说明源站只有这一条路由是真实存在的。

# 2. 判断是不是真的"全部 200"
- 用 JSON/文件后缀随便打：`/home/index.php` 与 `/home/index.asp`、`/home/zz.x` 同为 200 且反射 → 说明不是 type juggling，是兜底。
- 用 `-D -` 看头：`transfer-encoding: chunked`（无 content-length）、`cf-cache-status: DYNAMIC`、`server-timing: cfEdge;dur=N,cfOrigin;dur=M`（orign 有耗时说明真回源）。
- 反向验证：自建本地 CONNECT 代理复用同一条 CF 连接、或 `--resolve` 直连 CF anycast IP，结果相同 → 排除"首访/连接复用"导致的差异。
- 若服务端把 `?p50` 直接拼进跳转 href 而不 URL 编码额外字符，可考虑开放重定向/JS 注入小面（用 `"` `'` `<` 等探针测 href 插值是否可逃逸）。

# 3. 别被 Cloudflare 403 骗
- CF 托管 WAF 的统一 403 body 固定 4545 字节，`<!DOCTYPE html><!--[if lt IE 7]>...` + `Cloudflare` + `Ray ID` 字样；
- 实验法区分：**给一个已知 200 的路径带上可疑头/参数**，若同样固定 403 → 是 WAF 规则（如 X-Original-URL / X-Rewrite-URL 的头重写规则），**不是路径存在**；
- 静态拦截表记录：.env .git/* .htaccess .svn/* .DS_Store web.config wp-config.php *.bak 等，`%` 编码与大小写变体多数仍被拦（规则做了解码），但 `.env%20` `.env..` 会滑进普通落点。

# 4. 结论动作
- 若判定为 catch-all → 目录爆破/参数挖掘在该资产上无意义，改为：找源站（DNS 历史 / 未接 CF 的子域）、找姊妹资产、或在该壳的反射做 XSS/开放重定向等真正的攻击面。
```

# 实测来源
- 目标：https://www.e8yz003.com（Cloudflare，ANYCAST 104.18.10.222，LAX）
- 时间：2026-11-03（task 4 / intent 28）
- 结论：110+ 路径探测全为 catch-all；`/robots.txt` 唯一真实响应 `User-agent: *\nDisallow:`。
- 403 来源：Cloudflare 管理规则（X-Original-URL / X-Rewrite-URL 头重写 + dotfile/备份/配置名），非源站。