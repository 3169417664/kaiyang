# aj-captcha blockPuzzle 可编程过关 + 校验结果重放（实测路径）

适用：aj-captcha（anji-plus）blockPuzzle 前端。典型端点：
- GET  `/front/ajcaptcha?captchaType=blockPuzzle&clientUid=<uuid>&ts=<ms>`（通用部署为 `/captcha/get`）
- POST `/front/ajcheck`（通用部署为 `/captcha/check`）

## 0. 前置条件
- python3 + requests + opencv-python + numpy + pycryptodome
- 业务域前端签名头（本实例必须）：`Sign = md5( md5( md5("front"+KEY) + ts ) ) + ts`，另带 `timestamp: <ms>`、`Origin/Referer: https://<host>`。
  KEY 从前端 bundle 现取（本实例 `KEY=18a3257675b85febdfcdd83e7150c0b9`，换构建会变）。缺 Sign → 401/签名错误。
- 出口：该目标平台 mitm 代理 TLS 不通，须直连或经可用 HTTP 代理（本实例经国内代理 101.36.112.205:1081）；单出口串行，间隔 ≥1.5s。
- 判据只认 ajcheck 的 body：`{"code":200,"msg":"确定"}` ≈27B 为通过；`{"code":400336,"msg":"验证失败"}` ≈36B 为失败（HTTP 均为 200）。

## 1. 取图（素材与密钥明文下发）
```
GET /front/ajcaptcha?captchaType=blockPuzzle&clientUid=<uuid>&ts=<ms> HTTP/1.1
Host: <target>
Sign: <md5(md5(md5("front"+KEY)+ts))+ts>
timestamp: <ts>
Origin: https://<target>
Referer: https://<target>/
```
→ 200，JSON `data`：
- `secretKey` 16 位明文密钥（绕过成立的前提）
- `token` 本次票据
- `originalImageBase64` 背景图（本实例 310×155）
- `jigsawImageBase64` 拼图块（本实例 47×155 RGBA）
两张 base64 落盘解码为 PNG。

## 2. 缺口定位（关键，易错点）
从 jigsaw 的 `alpha>128` 求拼图块 bbox → `(y0,y1,x0,x1)`；
`piece = jigsaw[y0:y1+1, x0:x1+1]`，`mask = alpha/255`；
`band = original[y0:y1+1, :]` ← **只取拼图块所在的 y 行带，绝不用全图**

在 band 内做三路互验：
- A) `TM_CCOEFF_NORMED` 彩色 + mask
- B) `TM_CCOEFF_NORMED` 灰度 + mask
- C) 掩码 SSD 逐列暴力（band 高度小，成本可接受）

取 A/B/C 一致性最高的峰，候选间隔 >15px。实测本实例 A/B 同值收敛 x=229。

反面教材（实测）：全图匹配会命中背景多处暗区（并列峰 113–119 / 193–197），或退化为 inf（score=3.4e38、x=2），必然 400336。

## 3. 过关
```
POST /front/ajcheck
Content-Type: application/json

{"captchaType":"blockPuzzle",
 "pointJson":"<base64( AES-128-ECB/PKCS7(secretKey, '{\"x\":229,\"y\":5}') )>",
 "token":"<上一步 token>"}
```
→ `{"code":200,"msg":"确定"}`

## 4. 判真：阴性/阳性三发对照（必做）
用三个全新 token（每次重新 GET 换图），y 固定 5：
1. `x=1`（极左错位）→ `400336 验证失败`（36B）← 证明服务端真比对坐标
2. `x=155`（半宽错位）→ `400336 验证失败`（36B）
3. `x=229`（算法解）→ `200 确定`（27B）

只跑 ③ 不跑 ①②，无法排除「服务端根本不校验」的假阳性；只跑 ①② 不跑 ③，无法证明可利用。

## 5. 校验结果可重放（本实例实测，重要）
同一 token + 同一 pointJson 再次 POST /front/ajcheck 仍返回 `200 确定` → **成功结果不一次性消费**。
因此一次解出的 `(token, pointJson)` 可批量复用于 `/front/reg` 建号、`/front/login` 口令尝试等业务请求，无需每题重解。
注意：ajcheck **失败**后同一 token 即作废（须重新 GET 换图）；重放成立的前提是该 token 已成功过一次。

## 6. 拼 captchaVerification
`captchaVerification = base64( AES-128-ECB/PKCS7(secretKey, token + "---" + pointJson明文) )`

## 7. 使用
随业务请求 body 平铺提交：`{"captchaType":"blockPuzzle","captchaVerification":"..."}`
（本实例 `/front/reg`、`/front/send_email`、`/front/send_sms` 同契约）

## 8. 失败常见原因
- pointJson 传了明文 JSON → `0001 "Illegal base64 character 7b"`
- 全图模板匹配 → 并列峰/退化 inf → 400336
- y 取值不在拼图块行带内 → 必然错
- 走了平台 mitm 代理 → TLS EOF/连接重置，表现为全阴性假结论
- token 用错或已在失败后作废
- 缺 Sign / timestamp / Origin / Referer → 签名或跨域拦截