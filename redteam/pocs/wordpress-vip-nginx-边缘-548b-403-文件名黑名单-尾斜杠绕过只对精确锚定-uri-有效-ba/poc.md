## 结论
WordPress VIP + nginx 边缘的敏感文件名黑名单，作用在**归一化后的路径**上；绕过可能性取决于规则的锚定粒度，不取决于变体技巧的数量。

## 实测（bands.com，2026-11-11，30 GET / 3s 间隔）
| 请求 | 状态 | 长度 | 形态 |
|---|---|---|---|
| /wp-admin/install.php | 403 | 548 | nginx 拦截页（尾部 `<!-- a padding`） |
| /wp-admin/install.php/ | **200** | 851 | 真实 WP "Already Installed" 页 |
| /wp-config.php{,/,;, %2f}、//wp-config.php、.bak、.bak/、.save/、~/ | 403 | 548 | 全部同形 |
| /.env、/.env/、%2f、/./ | 403 | 548 | 全部同形 |
| /.git/config、/.git/config/ | 403 | 548 | 全部同形 |
| /wp-content/debug.log | 403 | 548 | 拦截 |
| /wp-content/debug.log/ 与 %2f | 404 | 51392/51395 | WP 主题 404（绕过生效、文件不存在） |
| /wp-content/debug.log// | 301 | 0 | nginx 规范化重定向 |
| /wp-content/object-cache.php{,/}、db.php{,/} | 500 | 0 | VIP drop-in 真被执行 |

## 判据
1. 先建基线：随机不存在路径 + 已知被拦路径，确认 548B/403 签名（sha256 前缀可作为站点指纹）。
2. 阳性对照必须同批次内出现 200（同一时段 200 与 403 并存），才能排除「IP 被统一封禁导致全 403」。
3. 变体返回 51KB 级 WordPress 404 主题页 = 请求已落到 PHP 层但文件不存在，属阴性，**不得**当作文件内容泄露。
4. 只有返回 200 且正文含 `DB_NAME|DB_PASSWORD|AUTH_KEY|SECRET_KEY`、PHP 源码特征或日志行（`PHP Fatal|Stack trace`）才算命中。
5. `wp-config` 类规则通常是子串匹配（含 `.bak/.save/~`），因此备份后缀也一起被拦——别指望备份命名差异。

## 转向建议
- 边缘静态面在此类 VIP 站点上收益极低（规则语义化、路径归一化彻底）。
- 拿到 500/0B 的 drop-in（object-cache.php、db.php）说明 PHP 执行路径通畅：一旦有任何写权限即可落 drop-in 直接执行代码，这比继续磨边缘绕过更值。
- 转向应用层：插件/主题注册的 admin-ajax action、`admin.php?handler=` 的 admin_init 分发面、REST 对象级权限。
