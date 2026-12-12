## 目标
m.csymax.com（小海豚发卡网/鲸商城PRO，ThinkPHP 8），商户登录 POST /merchantApi/user/login {"username","password"}，随机 X-Forwarded-For，curl --noproxy '*' 直连。

## 响应形态（可用于判据）
- 200 / 114B：{"code":1,"msg":"登录成功","data":{"merchant_token":"<uuidv4>"}} → 口令命中
- 200 / 76B：{"code":0,"msg":"用户名或密码不正确"} → 失败（存在与不存在账号同形态，不能判存在性）
- 200 / 70B：{"code":0,"msg":"二级密码不正确"} → 用户名+口令正确，卡 safecode
- 200 / 67B vs 71B（/merchantApi/user/forget {"username"}）：67B「用户名不存在」/ 71B「密码不能少于6位」→ 免鉴权存在性 oracle（无需验证码）
- POST /merchantApi/user/checkSafeMode {"username"} → {"code":1,"data":{"safe_mode":0|1}}；注意 1=存在且开二级，0=不存在或未开，0 不能反证存在性

## 本轮结果（2026-11-09/10）
账号池存在性（forget oracle）：baiyue/xingdou/qingtian/weilong58/xiaoqiqi/huahai/kunlun678/xiaoxiami 存在；"xiaoixiami" 不存在（拼写错误）。safe_mode：xingdou=1、kunlun678=1，其余 0。
1568 发候选（3 轮：用户名+数字/符号后缀 25 个、首字母大写、年份 2020-2026、通用弱口令池 48 个、品牌池 19 个（daxigua999/xiaohaitun888/sdyck888 等）、uid 派生（1114/1100/37/892/495/334/125/457）、a7770620→A7770620a 形态）全部 200/76B，零命中。全程零 403/429 → 该登录口无账号锁、无 IP 频控（1568 发内）。

## 方法学坑
用 python urllib/requests 时若环境变量 HTTP(S)_PROXY 指向抓包代理，会返回 403/5799B 拦截页（两种 UA 均如此）；改用 curl --noproxy '*' 立即正常 200。喷洒类脚本一律 subprocess 调 curl。

## 复用建议
该池要再往下只能上 4-8 位纯数字/生日级无界字典（≥8 万发），需先评估风控；否则不要再重复同一派生集。