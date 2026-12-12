# 图形验证码无噪点 → ddddocr 单次命中，「发码 + 注册」双环防自动化失效

## 结论
`/api/auth/captcha?purpose=register` 下发 5 位字母数字 PNG，**无噪点、无干扰线、无扭曲**，
本地 `ddddocr` 直接识别即可通过；同一图形码类型同时保护两个环节：

1. **发码环** `POST /api/auth/email-code`（防批量触发验证码邮件）；
2. **注册环** `POST /api/auth/register`（防批量建号）。

实测：发码环第 1 次识别即通过（邮件真实收到），注册环第 1 次识别失败（40010，说明闸门真实存在），
换图后第 2 次即通过 → **双环均不构成自动化门槛**，成功自助建号（201）。
可批量建号 + 向任意自有邮箱触发验证码邮件。

## 前置
- 只需 HTTP 客户端 + 本地 OCR：`pip install ddddocr`（本例 1.6.1）；
- 一个能收信的一次性邮箱（本例 mail.tm 的 fldubai.com 域）——**用自控邮箱，勿对他人邮箱发码**；
- 请求串行 ≥2.2s，避免触发频控。

## 完整链路
```python
import base64, json, time, urllib.request, ddddocr

B = "https://24sub.com"
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
ocr = ddddocr.DdddOcr(show_ad=False)

def post(path, body):
    req = urllib.request.Request(B + path, data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json", "User-Agent": UA}, method="POST")
    with urllib.request.urlopen(req, timeout=20) as r:
        return r.status, json.loads(r.read().decode())

def get_captcha():
    req = urllib.request.Request(B + "/api/auth/captcha?purpose=register",
                                 headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=20) as r:
        d = json.loads(r.read().decode())["data"]
    return d["challengeId"], ocr.classification(base64.b64decode(d["imageBase64"]))

# --- 环节 1：发码 ---
cid, ans = get_captcha()
print(post("/api/auth/email-code", {"email": "<自控邮箱>", "purpose": "register",
                                    "captchaChallengeId": cid, "captchaAnswer": ans}))
# 期望 {"code":0,"message":"success","data":{"sent":true}}；邮箱收到「验证码：XXXXXX」

# --- 环节 2：注册（图形码错误会回 40010，换图重试即可）---
time.sleep(2.5)
cid, ans = get_captcha()
status, body = post("/api/auth/register", {"email": "<自控邮箱>", "password": "<PWD>",
                                          "name": "KaiProbe", "code": "<邮件里的6位码>",
                                          "captchaChallengeId": cid, "captchaAnswer": ans})
print(status, body)   # 期望 201 {"code":0,"message":"注册成功","data":{"returnTo":"/dashboard"}}
```

## 实测回显（逐字）
```
① GET /api/auth/captcha?purpose=register
   → 200 / 19,331B
   {"code":0,"message":"success","data":{"mode":"image",
     "challengeId":"81e75595-93eb-489c-a745-07e719bdc885",
     "imageBase64":"iVBORw0KGgoAAAANSUhEUgAAAXAAAABw..."}}
   OCR = MPX9D

② POST /api/auth/email-code {"email":"...@fldubai.com","purpose":"register",
                             "captchaChallengeId":"81e75595-...","captchaAnswer":"MPX9D"}
   → 200 {"code":0,"message":"success","data":{"sent":true}}
   （mail.tm 收到主题「24Sub 注册账户验证码」，正文「验证码：906050，10 分钟内有效」）

③ 注册环第 1 次（OCR=5Zyru，challengeId=386c0f0b-...）
   → 400 {"code":40010,"message":"验证码错误或已过期，请刷新后重试","data":null}
   ← 阴性对照：闸门真实存在，不是「图形码根本不校验」

④ 换图后第 2 次（OCR=5BC9S，challengeId=3a8d057a-...）
   → 201 {"code":0,"message":"注册成功","data":{"returnTo":"/dashboard"}}
```

## 判据清单
1. 图形码图上肉眼/OCR 可读（无噪点/干扰线）；
2. `ddddocr` 在 N 次取图内可稳定通过（本例发码 1 次、注册 2 次，共 3 次取图命中 2 次）；
3. **必须有阴性对照**：故意传错答案应回 40010 而非直接放行 —— 否则是「图形码根本没校验」，
   属于另一类缺陷（更强，但要分开写）；
4. 能真实收信并完成注册（201 + returnTo），证明闭环而非仅接口受理。

## 常见失败原因
- **频控**：同邮箱/IP 连续发码会被限速（本例未测上限；串行 ≥2.2s 可避免）。
- **图形码一次性**：`challengeId` 与答案强绑定且单次有效，换环节必须重新取图。
- **OCR 库版本**：`ddddocr` 对不同字体的模型不同；识别持续失败时先人工确认图是否真的无噪点
  （有噪点的情况属于「弱但非零门槛」，需按命中率统计，不能只说「可绕过」）。
- **邮箱域名被拉黑**：换一次性邮箱域（mail.tm 的 fldubai.com 实测可用）。

## 未做 / 边界
- 未做注册接口防护验证（全程只建 1 个自有账号）；
- 未对他人邮箱触发发码；
- 未测试发码频率上限（配额红线）；
- 证伪条件：若同一图形码在 6 次换图内 OCR 连续失败，或服务端对同邮箱/IP 施加 429 使第二次取样被拒，
  则「可批量自动化」不成立。