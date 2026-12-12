# 适用场景
mm555.co 族白标盘管理线 vhost 已定位源站（本例 194.29.186.171，Host 固定管理线 vhost），需在动手前判清两件事：
1. admin 是否绑登录 IP 白名单（决定能否直接对口令层做单试/批量）
2. 登录失败回显能否当账号存在性 oracle（决定能否先枚举账号再撞口令）

# 前置条件
- 能过源站 geo 的出口（实测 CliProxy region-{TW,CN,VN,TH,PH,JP} 任一可用；每发换新 sid，403/geo 页即换 sid 重试，不消耗口令预算）
- GET https://<源站IP>/Member/Login（Host: <管理线vhost>）→ 200/7747B，页面含 textarea#pubkey（内联 BEGIN PUBLIC KEY）
- GET /Free/VCode 取 4 位图形码，ddddocr 识别（验证码每发独立取）
- 口令以 RSA PKCS1_v1_5 用页面公钥加密后 base64 提交
- python requests 必须 trust_env=False，或 curl --noproxy '*' / --resolve <vhost>:443:<源站IP>，防本机代理造出假 200

# 判据链（三层独立回显）
| 回显 | 大小 | 判定 |
|---|---|---|
| {"State":5,"Msg":"请输入正确的验证码!"} | 48B | 验证码错，先于口令校验（可用作请求到达口令层前的独立判据） |
| {"State":-1,"Msg":"登入的IP无效!"} | 39B | 账号绑 IP 白名单，当前出口不可用 |
| {"State":-1,"Msg":"用户名或密码不正确!"} | 49B | 请求已穿过 IP 层直达口令校验，账号维只卡口令 |

限速：响应头 X-RateLimit-Limit:150 / Window:60 → 每分钟 150 发预算，单试/小批量充裕。

# 复现步骤
1) 协议自检（验证码判据）：
POST https://194.29.186.171/Member/AjaxLogin?_=0.12
Host: <管理线vhost>
Content-Type: application/x-www-form-urlencoded

account=admin&password=<RSA(任意错口令)>&code=1234&mfacode=
→ 200/48B State:5「请输入正确的验证码!」= 协议链通、判据成立

2) 账号维判型（固定错口令 WrongPass123，每发独立取码+OCR，账号依次换）：
账号组（实测 9 个）：admin / mp555 / zzqq / bitop / xy8 / administrator / Admin / zzz / kf
→ 9/9 全部 200/49B「用户名或密码不正确!」，零发 39B
→ 结论 A：admin 在该线不过 IP 白名单，请求直达口令校验层，可直接对该线做口令单试/批量
→ 结论 B（关键阴性）：49B 与纯虚构随机账号（zzqq/zzz）逐字节同文 → 该线不存在账号存在性 oracle，不能靠回显筛账号，只能拿真口令撞；「49B=账号存在」这一在别族线上的假设在此站被推翻

3) 旁证：同轮 GET / 应为 200/8364B 管理员登录页——证明出口干净，49B 非 geo/黑名单脏回显。若 GET / 回 403/geo 页，先换 sid，不要把脏回显计入判型。

4) 已备口令库：1507 条候选（品牌/线路号/租户码/后台惯用组合），落盘待批量单试；每分钟预算 150 发，配合换 sid 控速。

# 会员账号锁态时效核验（同平台既有锁的持续观察）
对会员线源站 POST /Member/AjaxLogin account=mp555 连发 3 次（每发换 sid+有效验证码）
→ 3/3 200/78B {"State":-1,"Msg":"该帐号已经被锁定，请与上级联系!","Key":"04"}
→ 会员级账号锁持续 1 小时未自解，会员态通道（余额/改注单）继续冻结；Key:01 出现即锁已解除。

# 失败常见原因
- 403/11xxx B geo/黑名单页：出口被源站拒，换 CliProxy sid 或换 region，勿判为「IP 无效」
- OCR 错码率偏高导致大量 48B：先跑一轮 GET /Free/VCode 空转校准 ddddocr，或改人工接码
- 39B「登入的IP无效!」：该账号绑白名单（多见于有白名单线路），此时只能换豁免账号名或运营者 IP 段
- 全部回显同大小且 GET / 异常：大概率本机代理污染，requests 加 trust_env=False / curl 加 --noproxy '*'

# 证伪条件
① 任一账号出现 39B → 「无白名单」被推翻；② 某账号 49B 之外出现 State:1 或 Key 差异 → 「49B 非存在性 oracle」被推翻；③ mp555 任一发回 Key:01 → 会员锁已解除。