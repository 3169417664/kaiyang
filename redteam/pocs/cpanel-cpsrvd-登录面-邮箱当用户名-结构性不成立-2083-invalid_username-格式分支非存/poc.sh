## 结论
cPanel cpsrvd 的「邮箱当用户名」登录语义**结构性不成立**，不是口令问题也不是账户名问题。

## 实测矩阵

### 2083（cPanel Login，200|39597B，无 Server 头）
| # | user | pass | 结果 |
|---|------|------|------|
| A | info@beespoint.com | R3set!ByArtex2026（已知真实有效商户口令） | 401\|41B sha 88acdebe `invalid_username` |
| D | info@beespoint.com | Zz9!notreal（必错） | 401\|41B sha 88acdebe（**与 A 逐字节相同**） |
| E | zzqnosuch9182@beespoint.com | R3set!ByArtex2026 | 401\|41B sha 88acdebe（与 A 相同） |
| F | info%40beespoint.com | R3set!ByArtex2026 | 401\|41B sha 88acdebe（与 A 相同） |
| B | beespoint.com（无 @，同样非真实用户名） | R3set!ByArtex2026 | 401\|38B sha 8d9670be `invalid_login` |
| C | info（裸名） | R3set!ByArtex2026 | 401\|38B sha 8d9670be |
| G | zzqnosuch9182（裸随机名） | R3set!ByArtex2026 | 401\|38B sha 8d9670be（与 B/C 相同） |

A（真实存在邮箱+正确口令）与 D/E/F 逐字节同构 ⇒ 该分支完全不反映账号存在性与口令正确性。
B/C/G 逐字节同构 ⇒ 合法字符集下也不存在用户名 oracle。

### 2087（WHM Login，200|47378B，经 Tor socks5 19050）
| # | user | pass | 结果 |
|---|------|------|------|
| E1 | info@beespoint.com | R3set!ByArtex2026 | 401\|38B sha 8d9670be `invalid_login` |
| E2 | info | R3set!ByArtex2026 | 401\|38B sha 8d9670be |
| X | info@ex-not-hosted-9182.com（非托管域，http1.1） | R3set!ByArtex2026 | 401\|38B sha 8d9670be |

三发同构 ⇒ 2087 不放格式层拒绝，但也无域名/账号存在性 oracle，认证一律失败；会话恒 `whostmgrsession=~pre…`。

## 机理
- cPanel 账户名（系统用户 / 承租名）字符集为 `[a-z0-9]`、长度上限 16，**不可能包含 `@`**。
- 2083 登录处理器对含 `@ ! # + 空格 %` 的输入走格式拒绝分支（`invalid_username`），在查账户之前就返回。
- 因此即使邮箱确实是真实商户账号（本任务已由 fp-otp oracle 确认 info@beespoint.com 真实存在），它也永远不会成为合法的 cPanel 用户名。
- 2087/WHM 只接受 root/reseller，商户邮箱同样不是合法主体。

## 通道要点（复用时必读）
- **2083**：本机 IPv4 直连可用；Tor/17890 打 2083 是 000。需 `solve_chal.js` 离线复算 Imunify360 `wsidchk`，换 `wssplashchk`（Max-Age 3600）。真实 cpsrvd 响应**无 Server 行**，挑战页有 `server: openresty/1.31.1.1` —— 这是最可靠的「真实业务 vs 被墙」指纹。
- **2087**：本机 IPv4 与 mihomo 17890 均 TCP connect 超时（四个 SNI 全超时）；**唯一可用通道是 Tor socks5 127.0.0.1:19050**。别把通道限制记成端口不存在。

## 附带发现
- 表单字段名是 `user` / `pass`（不是 username / password）；AJAX 分支 `/login/?login_only=1`。
- 2083 失败页把提交的 `user` 值回填进 `<input value>` 并同步写入 `msg_code:` 注释；实测 `a"b<c>d'` → `a&quot;b&lt;c&gt;d&#39;`，`<c>` 计数 0，**已完整转义，不可 XSS**。但同一主机的 webmail(2096)/密码重置等其它 cpsrvd 模块是否同样转义，可作低成本复核点。
- `%40` 不被解码为 `@` 再判，而是把 `%` 当非法字符 → 同样 `invalid_username`，编码变体无法绕过格式层。