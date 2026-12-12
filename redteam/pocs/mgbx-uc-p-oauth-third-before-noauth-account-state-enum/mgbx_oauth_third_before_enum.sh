POST /uc/p/oauth/third/before HTTP/1.1
Host: www.mgbx.com
Content-Type: application/x-www-form-urlencoded;charset=UTF-8
tenantId: 0
Origin: https://www.mgbx.com
Referer: https://www.mgbx.com/en/login
Content-Length: 43

username=13000000001&telCountryCode=86


=== A. 冻结账号（94B）===
HTTP/1.1 200
{"code":-1,"msg":"The account is frozen already, please contact customer service","data":null}


=== B. 已注册未冻结（257B）===
HTTP/1.1 200
{"code":0,"msg":"success","data":{"isThirdLogin":false,"code":-10022,"msg":"<uuid>#13000000001_1","data":"86#13000000001","uuid":"<uuid>","judgeToken":"<REDACTED>"}}

要点：
- judgeToken 每次请求新签，可反复取；
- data.msg 里的 "<uuid>#<手机号>_1" 与登录链 prefixAuth 票据同构；
- data.data 原样回显账号记录里的 "国家码#号码"。


=== C. 不存在 / 查不到（54B）===
HTTP/1.1 200
{"code":-1,"msg":"Interval Service Error","data":null}


=== D. 编码错误对照（48B，非账号结论）===
Content-Type: application/json + {"username":"...","telCountryCode":"86"}
{"code":-1,"msg":"invalid_username","data":null}


=== E. 网关响应头（排除限流伪分叉）===
x-ratelimit-burst-capacity: 1000
x-ratelimit-remaining: 999
x-ratelimit-replenish-rate: 1000

实测数据（2026-11-02，40 连号串行，间隔 1.8~2.5s）：
- 13000000000 → 94B，冻结，3/3 稳定
- 13000000001 → 257B，已注册，3/3 稳定（judgeToken 每次新签）
- 13000000003 → 257B，已注册，5/5 稳定
- 其余 37 号（150/180/199 段）+ 随机 11 位 + 10000000000 + 空参 → 54B
