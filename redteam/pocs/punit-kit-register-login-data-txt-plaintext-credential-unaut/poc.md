# 钓鱼/仿牌 kit：受害者明文凭据文件非预期下载（复现手册）

## 0. 结论

某仿牌/钓鱼 Laravel 站点（`LoginRegisterController` 风格的 Login/Register kit，PHP 8.2/8.3 / Laravel 9.52.x）
在注册/登录/secret-key 确认环节把受害者提交的**用户名 + 明文口令（+ secret 值）+ IP + 浏览器 UA** 用
`file_put_contents("<name>_data.txt", ..., FILE_APPEND)` 追加写入**项目根目录**；
站点 DocumentRoot 误配为项目根（而非 `public/`），因此这些文件可被**零凭据 GET 直接下载**。

- 实测主站：`register_data.txt` 2,249 条、`login_data.txt` 3,713 条，合计 **5,962 条明文记录**
- 同 kit 另一部署（`stashpatrick.st`）：`login_data.txt` 250 条（91,200B）、`secret_data.txt` **160 条**（65,331B）
- `last-modified` 与请求时间同分钟 ⇒ 文件仍在**实时追加**，是活跃捕获
- 危害：批量**明文可复用凭据**，可直接凭据复用验证/接管受害者账号，并佐证站点为钓鱼 kit
- 对照知识库：`laravel-webroot-project-root-artisan-storage-log-disclosure`（根因相同——文档根=项目根），
  但那条打的是框架/日志/模板源码，本条打的是 kit 自己写的**业务凭据库**，文件、判据、影响完全不同

## 1. 前置条件

1. 目标为 Laravel（`Set-Cookie: XSRF-TOKEN/laravel_session`；404 为 Laravel 自定义页）
2. 存在 Login/Register 表单（文案常见 "Fee Login" / "Sign In" / "Bclub" 类仿牌风格）
3. 文档根 = 项目根（可用 `GET /composer.json` 200 一发确认；见对照条目）
4. 本机若有系统代理/TUN，curl 必须 `--noproxy '*'`，否则可能拿到代理生成的假 200/假 404
5. 全程只读；**不得**使用泄露文件中的任何账号去登录任何系统

## 2. 请求

```bash
T=https://<TARGET>

# 阴性基线（必须）
curl -sS --noproxy '*' -o /dev/null -w 'control %{http_code} %{size_download}\n' "$T/zz$(date +%s).txt"

# 凭据聚合文件（三个都试，任一命中即成立）
curl -sS --noproxy '*' -D reg.hdr -o register_data.txt "$T/register_data.txt"
curl -sS --noproxy '*' -D log.hdr -o login_data.txt    "$T/login_data.txt"
curl -sS --noproxy '*' -D sec.hdr -o secret_data.txt   "$T/secret_data.txt"
head -20 reg.hdr; head -30 login_data.txt; head -30 secret_data.txt
```

明文请求形态（无 Cookie）：

```
GET /secret_data.txt HTTP/2
Host: <TARGET>
User-Agent: <任意>
```

## 3. 判据

| 观察 | 判定 |
|---|---|
| `200` + `content-type: text/plain` + `content-length` 数十KB~MB | 命中 |
| 正文含 `-------------- Fee Login -------------`、`username =:`、`Password =:`、`-------------- IP Infos ------------`、`IP       :`、`BROWSER  :` | 确认为该 kit 的落盘格式 |
| `secret_data.txt` 额外含 `secret =: <值>` + 页脚 `By Web Dev <name>` | 同一 kit 的 secret-key 登录页分支 |
| `last-modified` 为近期（分钟级） | 实时捕获中，影响仍在扩大 |
| 随机对照 `.txt` 路径返回 404（或固定尺寸 Laravel 404 页，常见 6603B） | 排除 SPA/兜底伪 200 |
| 正文是 HTML 且体积很小 | CF 挑战页，不算命中 |

示例响应头（实测 stashpatrick.st/secret_data.txt）：

```
HTTP/2 200
content-type: text/plain
content-length: 65331
last-modified: Wed, 18 Nov 2026 23:03:31 GMT
server: cloudflare
```

## 4. 确认文件来源（源码佐证）

两种取法，任选其一：

1. `GET /storage/logs/laravel.log` → `grep -E 'LoginRegisterController|file_put_contents'`
2. `POST /register`（空/畸形参数）触发 500 调试页 → 栈帧中出现
   `LoginRegisterController.php:<line> file_put_contents("<file>.txt", ..., FILE_APPEND)`
   ⇒ 直接读到硬编码落盘文件名、邮件外发地址（报告脱敏）。
   同一页的 `report.context.env.application_path` 给出 cPanel 账户名，可用于站群归因。

## 5. 脱敏统计（只出聚合数字）

```python
import re
for f in ("login_data.txt", "register_data.txt", "secret_data.txt"):
    t = open(f, encoding="utf-8", errors="replace").read()
    u  = re.findall(r'username\s*=:\s*(.+)', t)
    p  = re.findall(r'Password\s*=:\s*(.+)', t)
    s  = re.findall(r'secret\s*=:\s*(.+)', t)
    ip = re.findall(r'IP\s*:\s*([0-9a-fA-F.:]+)', t)
    print(f, "records=", len(u), "uniq_user=", len(set(u)), "uniq_pw=", len(set(p)),
          "uniq_secret=", len(set(s)), "uniq_ip=", len(set(ip)))
```

报告与知识库只写：记录数 / 唯一账号 / 唯一口令 / 唯一 secret / 唯一 IP + 脱敏样本
（`a***@x.com`、`jf***f`）。原文只留在取证目录，**不复制进报告/知识库**。

## 6. 同类扩面

- 兄弟站：对主域查 CT（crt.sh / certspotter），同一 AutoSSL 证书 SAN 常含同 kit 多个域名；
  `application_path` 的 cPanel 账户、`laravel.log` 里的发件邮箱可交叉归因。
- **Cloudflare 前置不等于读不到**：拿到源站 IP 后 `curl --noproxy '*' --resolve <host>:443:<origin_ip>`
  可直接读同一文件（源站 nginx 未做访问控制、无 CF Authenticated Origin Pull 互信限制），
  边缘 403/挑战时优先试这条路。
- 同 kit 常见其它落盘名（盲测用，注意限速）：
  `secret_data.txt`、`card_data.txt`、`messages.txt`、`emails.txt`、`otp.txt`、`sms_data.txt`、
  `register_data.txt`、`login_data.txt`
- 若 `.txt` 命名不同：从 500 调试页/blade 源码 `grep -o 'file_put_contents([^)]*'` 拿真实文件名再取。

## 7. 失败时的常见原因

- `403`：面板目录 deny 或文件已清理；查 `laravel.log` 是否曾有写入记录，并试直连源站 IP。
- `404` 但日志确有 `file_put_contents`：kit 变体写到 `storage/app/` 等非根路径，试
  `/storage/app/<name>_data.txt`，或用 500 页读源码确认绝对路径。
- `200` 但正文是 HTML/极小：Cloudflare 挑战页或 SPA 兜底 —— 必看 `content-type`，勿判命中。
- 只有 `register_data.txt` 命中：登录流程走 `mail()` 不落盘，属变体，不影响结论成立。
- `last-modified` 很旧：仍构成泄露，只是捕获已停止，报告写"历史存量 N 条"。
- 全 404：确认文档根是否真的指向项目根（对照条目第 1 步），或 kit 版本未落盘。
- 同家族站全阴性（如 Jerry 品牌前端只走 `mail()` 外发）：换品牌/换 kit 家族再打，别在同一批镜像上重复。

## 8. 报告口径

- 类别：`info-expose` / 非预期直读受害者明文凭据（Data Exposure）
- 严重度：Critical（C:H/I:H：受害者凭据完整性/机密性全失，且可用于接管外部账号）
- 证据：GET 的响应头（状态码/content-type/content-length/last-modified）+ 脱敏计数 + 源码行号佐证
- **必须写清数据主体**：泄漏的是该 kit 钓到的受害者凭据，与目标品牌自身用户库的关联需另证
- 整改：DocumentRoot 指向 `public/`；凭据不得明文落盘，改为加密存储 + 文件置于 web 根外；
  对既有泄露文件做取证后删除并对受影响用户强制重置

## 9. 兄弟站复核记录（同 kit 多部署，证明打法可平移）

| 站点 | 命中文件 | 回显 | 规模 | 备注 |
|---|---|---|---|---|
| 主站（finding#323） | `register_data.txt` / `login_data.txt` | 200 / text/plain / 821,807B + 1,365,563B | 2,249 + 3,713 = 5,962 条 | PHP 8.3，文档根=项目根 |
| 新部署（finding#329） | `login_data.txt` | 200 / text/plain / **91,200B** / lm 2026-11-18 23:03:20 GMT | 250 条（唯一用户名 165 / 口令 158 / IP 160） | PHP 8.2.35 / Laravel 9.52.20 / APP_DEBUG=true / `/home2/<cpanel>/public_html/website_*` |
| 同部署另一路（finding#339） | `secret_data.txt` | 200 / text/plain / **65,331B** / lm 2026-11-18 23:03:31 GMT / server: cloudflare | 160 条（唯一 username 83 / Password 81 / **secret 79** / IP 88），附受害者 IP+UA | secret-key 登录页提交的 username/Password/secret 明文落盘；同站 login_data.txt 同一写入窗口 |

判定要点（复核时照抄）：

1. 阴性基线：`GET /zzqartx9182` → 404 / **6,603B**（Laravel Not Found 固定尺寸），排除 catch-all；
2. 对照文件：任一文件 404 不代表阴性（该部署可能尚无此类写入），**单个文件命中即可成立**；
   只出现在某一部署时用同形请求打其它兄弟站确认非同名误报；
3. 归属确认：`GET /register` → 405 + 1MB 级 Ignition 页，`report.context.env.application_path` 里的 cPanel 账户
   与同家族其它站一致 ⇒ 同一运营方多套并行部署；
4. 绕 CF 复核：`curl --noproxy '*' --resolve <host>:443:<origin_ip> https://<host>/login_data.txt`
   → 200 / nginx / text/plain / 同字节数，说明 Cloudflare 未提供任何访问控制；
5. 证书关联：certspotter / crt.sh 查同一张 AutoSSL 证书的 SAN，可一次性列出全部兄弟站。

注意：这些文件里的凭据属于**被该 kit 钓到的受害者**，与目标品牌自身的用户库无必然关联；
报告里必须写清数据主体，不要把"受害者凭据泄露"写成"该品牌用户库泄露"。