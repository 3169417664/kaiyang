# Aivora partner 登录/注册：GeeTest v4 icon 四元组业务侧真实接受 + 单次消费

## 一句话结论
Aivora partner 登录/注册链上的人机门是 GeeTest v4（`captcha_id=762bb553ca290f8a8e18e9e546797774`）。
用本地视觉管线（KB 1007）对 icon 题产出真实四元组后，把它按业务侧 7 键 DTO 投
`POST /partners/api/auth/email_verification_login`，业务侧**真接受**：回包从「无票 / 图验失败」锚
跃迁到业务语义 `{"msg":"UserNotExist","code":500}`。
同一四元组二次投 `POST /partners/api/auth/register` 回 `{"code":500,"msg":"Captcha has expired"}` ——
**四元组在业务侧单次消费、TTL 极短**。

即：图验门已彻底失效，剩余约束只有两个 ——
1. 一个已注册账号（或现场注册）；
2. 四元组必须「现取现投」，注册路径要在拿到新四元组的数秒内发出。

---

## 前置条件
1. 本机可直连 `static.geetest.com` 与 `gcaptcha4.geetest.com`（本例直连即可，无需代理）。
2. `python313` + Playwright(Chromium) + `numpy/opencv-python/onnxruntime` +
   SlimSAM-77-uniform 量化 ONNX + `sam_lib`(amg) / `match_lib`(match)。管线细节见 **KB 1007**。
3. 一只自控可读邮箱（mail.tm 实测可用），用来收 6 位登录码。
4. 一条能落到源站应用层的出口。本例：

```
curl.exe -x socks5h://<SOCKS出口>:4145 \
  --resolve ws.aivora.com:443:104.166.162.42 \
  -H 'Host: ws.aivora.com' \
  -H 'X-Forwarded-Host: api.aivora.com' \
  -H 'platform: ANDROID' \
  https://ws.aivora.com/partners/api/auth/...
```

> 注意：`socks5h` 是代理远端解析，`--resolve` 可能被忽略；要真正钉死源站请用 `socks5://` + `--resolve`（见 KB 1025）。
> `/partners/api` 下未注册路径一律 404/548B（nginx 精确白名单，见 KB 1039），路径穿越已判死（KB 1038），别浪费枪。

---

## 步骤

### 0. 取 captcha_id
从 partner 前端 `initGeetest4({captchaId:"..."})` 取到：

```
captcha_id = 762bb553ca290f8a8e18e9e546797774
```

该 captcha_id 为 adaptive 出题：8 次采样为 4 次 icon / 4 次 nine。**只用 icon**；
出 nine 就重新取 lot（nine 的 C(9,3) 枚举已判死，见 KB 1040）。

### 1. 取题面（真请求）

```
GET https://gcaptcha4.geetest.com/load?callback=geetest_<ts>
    &captcha_id=762bb553ca290f8a8e18e9e546797774
    &challenge=<uuid32>&client_type=web&lang=en
UA: Chrome/131    Referer: https://partners.aivora.com/
```

200，JSONP 内关键字段：
- `captcha_type: "icon"`
- `imgs`: `captcha_v4/policy/2e3ae005/icon/...`（300×200 背景）
- `ques`: 3 个 `static_resources/icon/...png`（128×128 RGBA），**数组顺序即点击顺序**

### 2. 本地视觉求解（见 KB 1007，参数原样）
- `amg(g=16, score_thr=0.70, stab_thr=0.70, dedup_iou=0.90, area 250~20000)`
- `match(masks, prompts)` 做旋转/尺度不变形状匹配
- 几何自检：两两距离 ≥22px、单点 ≥0.50、均值 ≥0.62，不合格弃投换 lot
- 按 `.geetest_bg` 的 `rect.w/300`、`rect.h/200` 双比值映射点击（别用 dpr）
- 每次点击后读 `.geetest_square_mark` 数量应为 1→2→3，然后点 `.geetest_submit_tips`(OK)

本例首 lot 实测：

```
lot1_03d6c274: PICK tri=[5,33,15]
  pts   = [[244.3,54.0],[151.6,117.8],[234.1,127.8]]
  scores= [0.784,0.567,0.478]
  click marks = 1 -> 2 -> 3
```

### 3. /verify 判据（SDK 自己发，只拦截解析）

```
200 geetest_<ts>({"status":"success","data":{
  "lot_number":"03d6c274242d4df8a33736869ab86bdf",
  "result":"success","fail_count":0,
  "seccode":{"captcha_id":"762bb553ca290f8a8e18e9e546797774",
             "lot_number":"03d6c274242d4df8a33736869ab86bdf",
             "pass_token":"3655e8bf…(64hex)",
             "gen_time":"1794199665",
             "captcha_output":"<REDACTED 512 字符 base64url>"}},
 "score":3})
```

四元组 = `lot_number / pass_token / gen_time / captcha_output`（+ `captcha_id`）。

### 4. 触发登录验证码（免 JWT，auth 子树可用）

```
POST https://ws.aivora.com/partners/api/auth/send_verification_code
Host: ws.aivora.com
X-Forwarded-Host: api.aivora.com
platform: ANDROID
Content-Type: application/json

{"account":"<自控邮箱>",
 "password":"<账号口令 sha256>",
 "verificationType":"LoginCodeValidate",
 "messageType":"EMAIL",
 "language":"en_US"}
```

回 `200 / 35B {"code":200,"msg":null,"data":null}`；邮箱实收
`subject=Login Verification`，正文 6 位码。

> 该端点另有收件人列表注入，见 KB 1024；`messageType` 是二值枚举，见 KB 1034。

### 5. 投四元组（7 键 DTO，图验门判定点）

```
POST https://ws.aivora.com/partners/api/auth/email_verification_login
Host: ws.aivora.com
X-Forwarded-Host: api.aivora.com
platform: ANDROID
Content-Type: application/json

{"account":"<自控邮箱>",
 "password":"<同一 sha256>",
 "verificationCode":"<6位码>",
 "lotNumber":"03d6c274242d4df8a33736869ab86bdf",
 "captchaOutput":"<512字符>",
 "passToken":"3655e8bf…",
 "genTime":"1794199665"}
```

回 `200 / 50B {"msg":"UserNotExist","code":500}`。

**判据**：`UserNotExist` = 图验四元组已被业务侧接受，请求已进入「用户存在性判断」层。
换成真实存在的账号（或先走注册）即可继续登录流程。

### 6. 单次消费（注册路径必须现取现投）

同一四元组再投注册：

```
POST https://ws.aivora.com/partners/api/auth/register
{"account":"<自控邮箱>","password":"<明文口令>","code":"<同一 captchaOutput>"}
```

回 `200 / 40B {"code":500,"msg":"Captcha has expired"}` —— 不是「验证失败」而是「已过期」，
说明四元组在业务侧**一次性消费**（登录侧已用掉），且 TTL 短。
注册必须：新取 lot → 求解 → 拿到四元组后**数秒内**投 register。

---

## 判据锚（回包长度/内容对照，一眼分辨卡在哪层）

| 回包 | 含义 | 处置 |
|---|---|---|
| `42B` / `50a7a429` | 无票（四元组未传/字段名不对/被过滤） | 核对 7 键名与 JSON 结构 |
| `40B` / `5a948477` 或 `73B` `ValidateCodeError` | 图验或验证码校验失败 | 换新 lot 重解；确认 6 位码未过期 |
| `50B` `{"msg":"UserNotExist","code":500}` | ✅ 图验已过，用户不存在 | 换已注册账号，或现场注册 |
| `40B` `{"code":500,"msg":"Captcha has expired"}` | 四元组已被消费/超 TTL | 现取现投，不能复用 |
| `404 / 548B` | 路径不在 nginx 精确白名单 | 别在未注册路径上耗枪 |

---

## 失败时的常见原因
- `/load` 一直出 nine：直接重取 lot；不要试图枚举九宫格（KB 1040 已判死 21/21 fail）。
- `/verify` 回 fail：坐标错或 prompt 顺序错；一个 lot 只能 verify 一次，失败就换 lot。
- marks=3 却不发 `/verify`：SDK 客户端几何前置门（三点近共线），换 lot。
- 登录回无票锚：检查 `captchaOutput/lotNumber/passToken/genTime` 四个键名与大小写，以及是否带了 `X-Forwarded-Host: api.aivora.com`。
- 注册回 `Captcha has expired`：不要复用登录用过的四元组；注册要在拿到新四元组的 5 秒内投。

---

## 证据（脱敏）
- 2026-11-09 12:47–12:51（UTC+8），本机 Windows；
  `python.exe autosolve.py 4`（Playwright headful Chromium，直连 geetest）
  → `lot1_03d6c274`：`/verify` 200 `status=success / result=success / fail_count=0 / score=3`，
  `captcha_output` 512 字符；
- `submit.py`（curl.exe 8.x + SOCKS5 + `--resolve ws.aivora.com:443:104.166.162.42`）
  → `/email_verification_login` 200/50B `{"msg":"UserNotExist","code":500}`；
  → `/register`（同一四元组）200/40B `{"code":500,"msg":"Captcha has expired"}`；
- 产物：`quad/lot1_03d6c274.json`、`lots/lot1_03d6c274/overlay.png`、`probe.jsonl`、`bodies/`、`submit.log`。