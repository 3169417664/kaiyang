# PHP use_strict_mode=0 会话固定原语：自造 session ID 被接受且穿过失败登录

## 定性与危害边界
- 核心原语成立：strict mode off（自造 ID 原样接受）+ 登录流程不轮换 sid（固定 ID 穿过失败登录）。
- 外部利用链不闭合（故 severity=low）：`session.use_only_cookies=1`（URL `?PHPSESSID=` 传 ID 被忽略并重签）+ Set-Cookie 无 Domain 属性（host-only，跨子域种 Cookie 需子域控制权，泛子域无公网 DNS）+ 存储 XSS 已证伪（finding #154）。「诱导管理员携带固定 ID 登录 → 劫持认证会话」缺 Cookie 注入渠道。
- 升级触发条件：后续在任意同系子域发现 XSS/内容注入，或应用改为签发带 Domain 的 Cookie → 立即重评升级。

## 前置条件
- 无需任何凭据。
- 能对目标源站 166.75.91.5:80 发送自定义 Host 头 + 自定义 Cookie 头的 HTTP 请求（直连环境普通 `curl -H` 即可；代理环境经 mihomo 时需 TCP 分片或 443 SNI 借道，见"失败常见原因"）。
- 入口：`http://166.75.91.5/admin/login.php`（Host 头为任意 *.go-baijia.com.cn 泛子域，明文 80 通道）；443 `https://go-baijia.com.cn/admin/login.php` 同行为。

## 判据速查（四象限分叉）
| 探针 | 现象 | 结论 |
|---|---|---|
| P1: `Cookie: PHPSESSID=aaaa1111bbbb2222cccc0099vv`（26 位，全部落在 [0-9a-v]） | 200，响应无 Set-Cookie | strict_mode=0，自造 ID 原样接受 |
| P2/P7: 同型 104 位超长 / 32 位 / 纯大写 `AAAA1111BBBB2222CCCCdddddd` | 200，无 Set-Cookie | 长度与大小写均不触发过滤 |
| P9: 带固定 ID `POST username=admin&password=<错口令>` | 200 登录错误页，无 Set-Cookie | 登录不轮换 sid = 会话固定核心原语 |
| P3: `Cookie: PHPSESSID=abc"def'ghi<jkl>mno$pqr$`（非法字符） | 200 且 `Set-Cookie: PHPSESSID=4maqp6mh7rilrfi9losqhgde0f; path=/` | 重签源于 invalid-key 字符过滤，非 strict mode（对照步） |
| Q1: 不带 Cookie 头，`GET /admin/login.php?PHPSESSID=aaaa1111bbbb2222cccc0099vv` | `Set-Cookie: PHPSESSID=atphu3qm69k8ujq3emc4330l14` | use_only_cookies=1，URL 钓鱼直通关闭 |

## 最小复现请求（P1）
```
GET /admin/login.php HTTP/1.1
Host: rand-p1.go-baijia.com.cn
Cookie: PHPSESSID=aaaa1111bbbb2222cccc0099vv
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36
Connection: close
```
期望：`HTTP/1.1 200 OK`，无 Set-Cookie 头。判据成立 = strict OFF。

固定原语补证（P9）：
```
POST /admin/login.php HTTP/1.1
Host: rand-p9.go-baijia.com.cn
Cookie: PHPSESSID=aaaa1111bbbb2222cccc0099vv
Content-Type: application/x-www-form-urlencoded
Content-Length: 37

username=admin&password=xG7qLmP9wrong
```
期望：200 登录错误页，无 Set-Cookie → 固定 ID 穿过失败登录存活。

## 会话配置附带钉死（统计面）
- 签发字符集 = 自定义 `[0-9a-v]` 恰 32 字符（38 样本 988 字符：wxyz 全零缺席 p=4.6e-38、32-bin 卡方 z=1.02 完全均匀、38/38 零重复、与时间相关 pearson=-0.001、零顺序漂移）。
- sid 空间 = 32^26 = 2^130 → session 预测/暴力伪造不可行。
- Set-Cookie 未带 HttpOnly 标志（复用时顺带复核响应头为准）。

## 失败时的常见原因
1. 代理环境（mihomo/Clash fake-ip + sniffer）打 80 明文自定义 Host 会被嗅探重路由污染 → 502/假响应：用 TCP 分片（先发 Host 行前半停顿再发剩余）或 443 SNI 借道（TLS SNI 用主域、HTTP Host 用泛子域），方法学见 KB id=492。
2. 自造 ID 必须落在签发字符集 `[0-9a-v]` 且长度 ≈26：含 wxyz 或特殊字符会被 PHP invalid-key 过滤重签，误判成 strict 开启。
3. `?PHPSESSID=` 钓鱼链走不通是预期行为（use_only_cookies=1），别当成探针失败。
4. 泛子域无公网 DNS，浏览器/真实客户端解析不到 rand-pX 子域——本原语全部用 raw socket/curl 以 Host 头直打源站 IP 实现。

## 证伪条件（本条何时作废）
- P1 型自造合法 ID 的响应出现 Set-Cookie 重签（strict mode 开启）；
- 新签发 sid 中出现 wxyz（签发字符集变更）。

## 复现环境存档（原始证据）
provenance：macOS 本机（Mac-mini.local，工作目录 i170），2026-11-03 03:28–03:55 (UTC+8)，python3 raw-socket 分片脚本 `sample_frag.py`/`probe_strict.py` 经 `socks5://127.0.0.1:17890` (mihomo) 出口，采样+探针共 ~52 请求间隔 ≥1.15s 零封禁；原始头与 CSV 存档于 `i170/samples/`（strict_probes.csv + hdr_*_*.txt），统计脚本 `i170/analyze32.py`/`i170/analyze.py`。