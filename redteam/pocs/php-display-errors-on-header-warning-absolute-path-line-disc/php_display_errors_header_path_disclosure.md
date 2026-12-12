# PHP display_errors=On + header() 拼接未过滤输入 → 警告回显绝对路径与源码行号

## 前置条件
- 目标是 PHP 站点，php.ini 中 `display_errors=On`（错误直接进 HTTP 响应体，而非只进 error_log）。
- 存在把不可信输入**直接拼进响应头**的代码，典型是跳转/搜索落地页：
  `header("Location: http://www.baidu.com/s?wd=" . $_POST['code']);`
- **必须用真实主机名 URL 访问**（如 `http://TARGET/`）。用「源站 IP + Host 头」通常落到默认 vhost，跑到别的站点，不触发本脚本。

## 复现

```bash
# ① 正常分支：证明 code 被拼进 Location 头
curl -sS -i -X POST 'http://TARGET/' \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data 'code=test&Submit=1'
# 期望：HTTP/1.1 302 Found
#       Location: http://www.baidu.com/s?wd=test

# ② CRLF 分支：触发 header() 警告
curl -sS -i -X POST 'http://TARGET/' \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data 'code=test%0d%0aX-Injected:1&Submit=1'
# 期望：HTTP/1.1 200 OK（不再 302），响应体首部：
#   Warning: Header may not contain more than a single header, new line detected
#   in /www/wwwroot/<站点目录>/index.php on line 9
```

注意：第 ② 步状态码从 302 变 200 本身就是判据的一部分 —— header() 抛警告后原跳转未生效，页面继续正常渲染（HTML 正文照常返回）。

## 判据
响应体出现：

```
Warning: Header may not contain more than a single header, new line detected in <绝对路径> on line <N>
```

且重复发送稳定复现（同一路径、同一行号）→ 成立。

泄露内容有三层价值：
1. **Web 根绝对路径**（如 `/www/wwwroot/<站点目录>/`）→ LFI 读文件、日志包含、文件写入落点、宝塔面板路径定位；
2. **部署目录名**：宝塔多站点惯例为 `/www/wwwroot/<域名去点>_com/`，目录名常暴露同服务器上的其它站点命名，可据此横向猜测兄弟站；
3. **源码行号**：可结合报错行为反推该行代码结构，辅助后续参数/分支探测。

## 失败时的常见原因
- **只 302 无 Warning** → `display_errors=Off`，或已加输入校验 / 对值做了 `rawurlencode`（换行被编码，header 合法）。
- **返回的是别的站点页面** → 没用主机名访问，命中默认 vhost；务必用 `http://<域名>/` 而非 `http://<IP>/` + Host。
- **403 / 连接重置** → 前置 CDN/WAF 拦了 `%0d%0a`；可换 `%0a`、`%0d` 单发试，或改打其它同样拼 header 的参数名。
- **值被过滤成空格或空** → 该参数有 input filter；找同站点其它跳转点（登录成功跳转、短链、搜索）复测。

## 后续利用边界
- 本例 PHP 的 header() 会**拒绝**含换行的值（这正是警告来源），因此只能拿到信息泄露，**不能**据此做真正的响应头注入 / 响应拆分（HTTP Response Splitting）。PHP ≥ 5.1.2 普遍如此。
- 想升级价值：把泄露的绝对路径喂给文件包含/上传落点面；把站点目录名丢进同 IP 的 vhost 枚举字典。
