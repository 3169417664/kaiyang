## 判据（与 finding 469 / kb 7288 同一套 oracle）
| 回显 | 字节 | 含义 |
|---|---|---|
| {"State":-1,"Msg":"登入的IP无效!"} | 39 | 卡账号级 IP 白名单，口令未校验 |
| {"State":-1,"Msg":"用户名或密码不正确!"} | 49 | 已过白名单、已验证码，仅口令错 |
| {"State":-1,"Msg":"该帐号已经被锁定…","Key":"04"} | 78 | 锁号（连错 5 次） |
| {"State":5,"Msg":"请输入正确的验证码!"} | 48 | OCR 失败，重取码即可 |
| {"State":1} | — | 登录成功，落盘 cookie 转后台 |

## 复现协议（Python：requests + ddddocr + pycryptodome + CliProxy）
1) 前置：CliProxy 多区出口（TW/HK/PH/VN/TH/JP），每发换独立新 sid；requests 固定 Host 头直连源站 + verify=False；本机有代理时 trust_env=False。
2) GET https://<源站>/（Host: <租户码>-<brand>.mm555.co）→ 200/8364B「管理员登录」，textarea#pubkey 取 RSA 公钥。
3) GET /Free/VCode?_=<ts> → ddddocr 识别 4 位码；非 [0-9A-Za-z]{4} 就重取（≤3 次）。
4) password = base64(PKCS1_v1_5(公钥).encrypt(候选口令))。
5) POST /Member/AjaxLogin，体：account=<候选账号>&password=<enc>&code=<ocr>&mfacode=，头：Host: <管理线域名>、X-Requested-With: XMLHttpRequest、Origin/Referer: https://<管理线域名>/。

## 口令维（本例 70 条全 miss，字典构造记录在案，同族站可直接复用）
租户码及变体：xy8、xy8888、xy8@123、xy8@2024、xy8@123456、30107071、30107071@123
品牌/库名：mm555、Mm555@2024、mm555@123、H5KJ@123、NMCHK6@123（H5KJ/NMCHK6 为该租户库名）
会员口令复用：As123123、As123123q1 及后缀变体（普通会员账号口令投管理线）
通用后台弱口令：Aa1234567、woaini1314 等
——结论：该盘管理口令非「租户码/品牌/库名/会员口令」任一派生，同族打点时此 70 条可作先验排除集。

## 收口判据与证伪条件
成立判据：70 发全部 200/49B；grep -c '49B' = 70；grep -c 'IP无效' = 0；grep -c '"State":1' = 0；grep -c 'Key":"04' = 0（未触发锁号，口令被真实校验）。
证伪条件：①任一发回 39B →「xy8 豁免白名单」被推翻；②任一口令回 State:1 →「70 条全 miss」被推翻；③出现 Key:04 → 在线口令未真正校验，本结论作废。

## 失败常见原因
- 走 CDN/代理出口落到被 geo-403 的区（403/11.5KB 自绘页不是应用行为），换 sid 重发。
- 忘了换独立 sid 或固定单出口：同账号连错 5 次即 78B Key:04 锁号，先换号。
- 用户线/管理线脚本混用：用户线登录页无 pubkey、明文口令，管理线必须 RSA——先看页面字节数（7024B 用户线 / 7747-8364B 管理线）。
- 伪造 XFF/X-Real-IP/CF-Connecting-IP 全部无效，源站取 TCP 真实对端，别浪费发包。