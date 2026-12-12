# 场景
目标给的是高防/CDN 后的子域（本例 ym.<主域>），实际为空壳。本条目回答：真实业务在哪、暴露面长什么样、已验证的利用链如何拼、当前卡点是什么、下一步怎么打。

# 前置条件
- 已定位真实源站与真实 Host（方法见知识库「高防/CDN 子域 CNAME 链终结 127.0.0.1」条目：主域 A 记录 + Host 头对照）。
- 平台代理出口 IP 被目标侧 ban（经代理访问返回 403 "xxx:80 is ban"），所有请求必须 `--noproxy '*'` + `--resolve <真实Host>:443:<源站IP>` 直连。

# 入口验证（一步锚定）
```
curl -sk --noproxy '*' --resolve www.<主域>:443:<源站IP> https://www.<主域>/ -o /dev/null -w '%{http_code} %{size_download}\n'
curl -sk --noproxy '*' --resolve www.<主域>:443:<源站IP> https://www.<主域>/ | grep -o 'lsvn[^>]*'
```
判据：200 + 六零导航页首页；页面 meta `lsvn=<base64>`（如 djIuNy4w → v2.7.0）即产品版本指纹；响应会下发 PHPSESSID。

# 暴露面清单（LyLme Spage v2.7.0 典型）
- `/admin/login.php`：后台登录，内置「六零导航页网站防火墙」（WAF）+ 登录限速（会话级，可绕过）。
- `/apply/index.php`：前台收录申请，`url=` 参数存在 server-side request validation 面（可做 SSRF/内网探测）。
- `/include/validatecode.php`：验证码，ddddocr 可破解。
- `/admin/ajax_link.php`：域名授权校验（未带正确会话返回「当前域名[xxx]非预期」）；`?submit=update` 是任意 zip 解压写站点根的原语。
- `/install/`：已锁（install/install.lock 存在），重装路线封死。
- 常规泄露路径（.git / .env / backup*.zip / data/ 等）：全部 404。

# 已验证可拼的利用链（知识库弹药）
1. SYS_KEY 硬编码（'lylme_key'）：知道后台 user/pwd 即可离线伪造 admin_token（见知识库 SYS_KEY 硬编码条目）。
2. 后台 `ajax_link.php?submit=update` 任意 zip 解压到站点根 → webshell → 命令执行（见知识库 ajax_link.php 任意解压条目）。
3. 前台 `apply/index.php?url=` SSRF + ddddocr 弱验证码 + 会话级可绕过的登录限速。
串法：后台凭据 → 伪造/直接登录 admin → ajax_link.php 解压 getshell → 读站点目录（拿导航源码 + 数据库连接串）→ 连库导数据 → 宝塔/root 提权。

# 当前卡点与阴性结论
- 30+ 常见弱凭据组合已验证排除（admin/常见弱口令均不命中）。
- 下一步优先级：
  a) 更大字典慢速凭据强度验证（admin 及可能的自定义用户名，绕过会话级限速）；
  b) 核对 LyLme Spage 历史 CVE（如 2025-4543）在 v2.7.0 是否修复；
  c) 利用 apply/index.php 的 SSRF 做内网/旁站探测找跳板。

# 失败常见原因
1. 忘了 `--noproxy '*'`：流量走平台代理 → 403 ban，误判目标挂了。
2. 用 ym 空壳子域做 Host 打源站 → 宝塔兜底页「没有找到站点」，误判无业务。
3. 高防 CNAME 链 TTL 短，DNS 结论标注时间戳，隔天复测。
4. 直接打 /install/ 重装路线：install.lock 在，死路，别浪费时间。