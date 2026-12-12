# WD/问鼎 APP 通道：网易易盾 validate 外部打码绕过 → 自动注册 + 直接下发登录 token

## 适用面与原理
- 入口：POST /api/v1/member/register（APP 1.9.5，identifier=com.natone.tesnaor，merid=1019）
- 人机校验：网易易盾 validate 是注册的唯一人机校验（GET /api/v1/token 回 isRegisterCaptcha="1"）
- 关键弱点：APP 专属 captchaId=615c6f96aa44469d995dc3f2a7eba7b9 的 validate 为无状态直连校验，
  2captcha（method=yidun）离线解出的 validate 服务端照单全收——不绑定目标浏览器会话、不绑定 IP，
  等价于可批量自动化注册；且注册响应**直接下发登录 token**（无需二次登录）
- 对照（别踩）：H5 线 captchaId=175366d489bf430984570be01c4e0632 的离线 validate 会被服务端
  二次校验拒绝——APP 通道校验强度明显弱于 H5。换目标时优先从 APK 的易盾初始化参数里抠
  APP 专属 captchaId 去打，不要拿 H5 线的 captchaId 硬套

## 前置条件
1. 境外出口：大陆境外 IP 会被 EdgeOne 地域拦截，需走 HK socks5
   （socks5h://<REDACTED>@222.167.186.81:6011），并带请求头 X-Forwarded-For: 223.5.5.5
2. android 13 头签名公式（APK 1.9.5 InterceptorUtil.buildHeaderMap 逆出）：
   - appKey = rnd(100..998) + 'D^u1kN3*T!' + keyList[GMT+8小时+4] + '-' + 毫秒时间戳 + 同一个rnd + '4'
   - key16 = md5(appKey) 的 [4:20] 切片
   - token 头 = Base64(AES-128-ECB(key16, 明文token))；匿名阶段明文为空串 ''，
     拿到服务端 token 后明文换成 token 原文
3. 每请求必带头集合：version/app_version=1.9.5、app_build=195、device=android、
   timestamp=<毫秒+rnd>、merid=1019、identifier=com.natone.tesnaor、customeruid=空、
   site-code=空、device-model=Xiaomi M2012K11AC、os-version=13、current-line=line-0、
   User-Agent=Mozilla/5.0 (Linux; Android 13; M2012K11AC) ...、X-Forwarded-For=223.5.5.5
4. 2captcha 账号有余额（yidun 单次约 1 分钱）；ddddocr 用于图形码分支识别

## 四步链（照做即复现）
### ① 拿匿名会话 token
GET https://wswdrk.mcglzx.com/api/v1/token
（android 13 头，token 头 = Base64(AES-ECB(key16, ''))）

判据：HTTP 200
{"code":200,"msg":"","data":{"token":"<32hex>","registable":1,"isCaptcha":"1","isRegisterCaptcha":"1",...}}
且 Set-Cookie: HTTP_TOKEN=<同值>。registable=1 才允许注册。

### ② 解易盾 validate（本打法的核心）
GET https://2captcha.com/in.php?key=<YOUR_2CAPTCHA_KEY>&method=yidun\
    &sitekey=615c6f96aa44469d995dc3f2a7eba7b9\
    &pageurl=https://wswdrk.mcglzx.com&userAgent=<Android UA>&json=1
→ 轮询 GET https://2captcha.com/res.php?key=<YOUR_2CAPTCHA_KEY>&action=get&id=<in.php返回id>&json=1

判据：{"status":1,"request":"CN31_iZaWKBb6..."}——CN31_ 前缀、约 531 字符的长串即 validate 真值。
全程无需目标站浏览器上下文；换目标时 sitekey/pageurl/userAgent 按目标替换。

### ③ 图形码分支：拿 code 字段值
GET https://wswdrk.mcglzx.com/api/v1/captcha?timestamp=<ts>&token=<urlencode(Base64(AES令牌))>&device=android
→ HTTP 200 image/png（实测 1666B），ddddocr 识别 4 位数字（实测 7151）。

### ④ 注册（人机校验已被 ② 打穿）
POST https://wswdrk.mcglzx.com/api/v1/member/register
Content-Type: application/json
（android 13 头；token 头 = Base64(AES-ECB(key16, 步骤① data.token))）

{
  "username": "wd<6位随机>",
  "password": "<Base64(AES-128-ECB/Pkcs7, key='3os9vVsjxUnAjerl')(自设明文口令 <REDACTED>)>",
  "imei": "<32位hex>",
  "code": "<步骤③识别值>",
  "topId": "", "sourceLink": "", "aPlanId": "",
  "validate": "<步骤②的 CN31_ 真值>"
}

判据（绕过成立）：HTTP 200
{"code":200,"msg":"","data":{"member":{"memberId":"46883658","memberName":"wd522845",
 "regTime":"2026-11-04 00:26:46","currentIp":"222.167.186.81","yxToken":"<32hex>",
 "hasChangeLoginpass":"Y"},"token":"<登录token 32hex>"}}
—— 注册成功且**响应直发登录 token**，可直接打后续登录态接口，等价于越过注册人机校验的批量造号能力。

## 判据与阴性对照
- validate 一次性：同一 validate 第二次提交（去掉 topId/sourceLink/aPlanId 同样）→
  {"code":1003,"msg":"验证码验证失败"}。一次打码任务只能完成一次注册；批量注册需每轮重新打码。
- topId/sourceLink/aPlanId 三字段非强制，去掉不影响注册成功。
- H5 通道（captchaId=175366d489bf430984570be01c4e0632）离线 validate 被拒：服务端对 H5 线
  做二次校验，本打法不要往 H5 线迁移（fact 1875 已证否）。

## 失败常见原因
- code:1003 验证码验证失败 → validate 已消费/过期/与 captchaId 不匹配 → 重新打码
- 连接被拦/返回地域拦截页 → 未走 HK socks5 出口或缺 X-Forwarded-For 头
- 签名被拒/4xx → appKey 公式拼错：keyList 按 GMT+8 小时+4 取、首尾 rnd 必须同一值、
  时间戳必须毫秒；key16 取 md5(appKey)[4:20]
- 2captcha 返回余额类错误 → 充值；res.php 轮询间隔 ≥5s
- code 字段错 → 图形码过期，重新取图重新识别

## 节奏与出处
2026-11-04 00:24-00:27 CST，ARTEX 工作机（python3.13 + pycryptodome + ddddocr + 2captcha），
经 HK socks5 直连 https://wswdrk.mcglzx.com，单线程、请求间隔 ≥5s。
证伪条件：注册所得 token 打 /api/v1/member/index 仍 401，或换全新 validate 不再被接受 →
「APP 通道可被外部打码稳定绕过」需重新评估。