# Webmin 2.110 未认证 .conf 读取：可读面与穿越边界（实测）

## 结论
stock Webmin 2.110 整棵发行树只有 6 个 .conf：
`nis/nisupdate.conf`、`pserver/cvsweb.conf`、`ssh2/ssh.conf`、`ssh2/telnet.conf`、`telnet/ssh.conf`、`telnet/telnet.conf`。
实测目标（200.123.101.84:10000, Webmin 2.110）只安装了 nis 一个可读项，其余 5 个 404。
这 6 个文件全部是随软件分发的样例/许可证注释，不含主机名、路径、口令 → 该漏洞不构成凭据面。

## 为什么穿越不成立（源码）
- miniserv.pl 2.110 第 2032 行把 `@unauth` 正则用在 `simplify_path()` 归一化后的 `$simple` 上；
  `simplify_path` 会把 `..`/`...` 段就地归并（第 2851-2880 行），所以 URL 里的 `../` 到不了白名单。
- 文件实际查找为 `$root.$sofar`（第 2285 行，`$root`=Webmin 安装根），即便路径匹配白名单也无法越出安装根。
- 因此 `^[A-Za-z0-9\-/_]+\.conf$` 只泄漏安装目录内的 .conf，`/etc/webmin/*` 运行时配置读不到。

## 实测失败的变体（可直接复用为判据）
| 请求 | 结果 |
|---|---|
| /nis/../../etc/webmin/miniserv.conf | 404（simplify 归并后仍按 root 查找） |
| /nis/%2e%2e/%2e%2e/etc/webmin/miniserv.conf | 200/登录页（未命中白名单） |
| /nis/..%2f..%2fetc%2fwebmin%2fminiserv.conf | 200/登录页 |
| /nis/....//....//etc/webmin/miniserv.conf | 200/登录页 |
| /unauthenticated/../etc/webmin/miniserv.conf | 404 |

## 口径
- 想扩大战果只有两条路：目标装了第三方模块且其目录内有含敏感信息的 .conf；或拿到 Webmin 账号。
- 该面本身按 low 收口，不值得为它做口令爆破（尤其第三方托管主机有锁号/失败封禁风险）。