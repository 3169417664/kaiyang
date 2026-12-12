# LyLme Spage 前台 apply/index.php 注入面阴性定性（应用层 WAF + 引号转义双防护）

## 结论
前台链接提交接口 `/apply/index.php?submit=post`（POST name/url/group_id/icon/authcode）**非注入突破点**：
1. 单引号/双引号闭合探测不触发任何 DB 报错（无 error-based 面）——引号被转义（addslashes / myquery 参数校验转义）或查询已参数化。
2. time-based（sleep）与 or 语句被 LyLme 自带「六零导航页网站防火墙」应用层 WAF 关键词拦截页阻断，即使 sleep( 前后加引号仍被识别。

## 前置条件
- 同一 PHP session 先 `GET /include/validatecode.php` 取验证码图，用 ddddocr 识别后随表单提交 authcode 字段。
- 直连源站（--resolve 指向源站 IP，绕过任何前置 CDN）。

## 复现步骤

### ① 引号闭合测试（证明转义/参数化，非注入点）
```
POST /apply/index.php?submit=post
group_id=1&name=t'st"x&url=https://example.com/uniq1&icon=&authcode=<ocr>
```
判据：返回 `{"code":"200","msg":"请等待管理员审核"}`，无 SQL 报错、正常入库待审 ⇒ 引号被转义或参数化，name/url 均非 error-based 注入点。

### ② time-based 测试（证明应用层 WAF 在位）
```
POST /apply/index.php?submit=post
group_id=1&name=tx'and(sleep(3))and'y&url=https://example.com/uniq3&icon=&authcode=<ocr>
```
判据：返回拦截页，标题「六零导航页网站防火墙」，正文「您的请求带有不合法参数，已被网站防火墙拦截！您提交的内容包含危险的验证请求」；响应耗时 ~0.4s（无 sleep 延时）⇒ time-based 路径被关键词拦截压制。

## 失败常见原因
- 验证码识别失败 → 接口直接返回验证码错误，不会走到 SQL 层，误判为「无注入」。先确认普通 payload（步骤①）能返回「请等待管理员审核」。
- 走 CDN 前置而不是源站直连 → 拦截页文案可能不同，且可能叠加 CDN 层 WAF。
- sleep/or 语句被拦不代表没有其他注入面——这只是该接口的关键词拦截，别把 WAF 拦截当成「注入失败」或「注入成功」的证据。

## 后续方向（别在本点重复试错）
- 关注历史注入 CVE 是否在 v2.7.0 修复：CVE-2025-4543（ajax_link sort 注入）、CVE-2024-9788/9789/9790。
- 更优路径见同目标其他弹药：SYS_KEY 硬编码伪造 admin_token、ajax_link.php 任意解压、前台 SSRF、后台登录限速绕过。