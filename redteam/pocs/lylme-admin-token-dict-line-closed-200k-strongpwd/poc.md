# LyLme Spage 后台离线 admin_token 字典线终轮（pwds_v4）0 命中 —— 字典线正式关闭

## 结论
对目标 LyLme Spage v2.7.0 后台（username=admin），用离线 admin_token 校验 oracle 累计跑 >20 万组密码全部 0 命中，且默认安装密码 lylme123456 明确在字典内未命中 → 目标管理员密码为强密码（不属于任何常见弱凭据集合），本地 oracle 字典线正式关闭。后续凭据面只剩社工/泄露面（泄露库、邮箱、云凭证等），没有更多本地 oracle 可打。

## 前置条件
1. LyLme Spage 后台路径 /admin/，登录走 admin_token Cookie。
2. SYS_KEY 硬编码 'lylme_key'（详见 kb 2205 离线伪造器），可离线 authcode() 伪造任意 (user, pwd) 的 admin_token，无需打登录接口 → 绕过限速/验证码/WAF。
3. oracle：打 /admin/index.php（或 /admin/ajax_link.php），带伪造 token；密码正确 → 200（保持登录态），密码错 → 302 login.php。判据是状态码，非 body。
4. 需锁定 username=admin（目标唯一真实管理员账号）。

## 命令
```bash
python3 lylme_token_brute2.py users.txt pwds_v4.txt   # users.txt 只含 admin
# 日志：brute_v4_2603.log
```
脚本逻辑：对每条 pwd 用 lylme_token.py 的 authcode()（key='lylme_key'）生成 admin_token → curl GET /admin/index.php → 302 视为未命中，200 视为命中落盘。oracle 无限速（已实测连续数万请求无拦截、无 302 假阳性）。

## 累计验证量（三字典合并复核）
| 轮次 | 字典 | 组数 | 结果 |
|---|---|---|---|
| pwds_v2 (#2584) | 站点词根×50后缀 + 默认密码 lylme123456 | 7 用户 × 9871 = 69097 | 0 命中 |
| pwds_v3 | xato 100k 派生去重 87054 | 87054 (admin) | 0 命中（brute_v3_resume.log 'done, hits: []'） |
| pwds_v4 (本条) | NCSC 100k 去重 46279 | 46279 (admin) | 0 命中（brute_v4_2603.log 'done, hits: []'） |

合计 >20 万组 0 命中。

## 判据（判定"跑完了且可信"）
- 日志首行 `candidates: 46279  users: 1  pwds: 46279`
- progress 行 500→46000 完整覆盖 46279/46279，无中断
- 末行 `done, hits: []`
- 全程无 302 假阳性（命中判据严格取 200）、无拦截/封禁
- `wc -l pwds_v4.txt` = 46279 复核一致
- `ps aux` 无残留 lylme_token 进程（运行确实终结，非僵尸）

## 失败/误判常见原因
1. **进程假跑**：日志 mtime 不更新 + ps 无进程 = 僵尸，须重跑（参考 kb 1610 判别法）。
2. **302 假阳性**：伪造 token 时 sid/时间戳参数写错会让正确密码也 302，先拿一个已知错误密码做 302 基线、再人工核对 authcode() 移植是否逐行一致（kb 2205 selftest）。
3. **代理污染**：本机有 mitm 代理时状态码可能被改写，curl 加 --noproxy '*' 直连源站。
4. **走 CDN 而非源站**：必须直连源站 IP（nginx+PHP 后端），经 CDN 会先在边缘吃掉请求。

## 对同类目标的处置指引
- 命中前提是目标没改默认密码：先把 lylme123456 和站点词根字典放在第一波打（快），打完没中就别恋战，超过 ~2 万组仍未命中基本可判强密码。
- 强密码判定成立后，剩余攻击面收敛为：8888 宝塔面板真实入口、SSH 22 弱凭据（慢速）、宝塔 888 安全入口（8 位随机串，无 oracle，只能穷举但成本极高）。凭据线转社工/泄露库面。