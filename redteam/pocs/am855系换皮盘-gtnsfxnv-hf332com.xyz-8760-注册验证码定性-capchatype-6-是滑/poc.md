# am855 系换皮盘滑块验证码完整破解（已跑通）

适用：`am855`/`鸿发国际` 一类换皮盘，前端 Vue3+Vite SPA，接口全走 `/tools/_ajax/<Action>`。
落地域形如 `https://<xxx>-<xxx>com.xyz:6524`（同族还有 :8760 口，协议一致，网关规则略有差别）。

## 0. 前置条件（缺一就卡住）
1. **必须带 `Referer: https://<host>:6524/` 和浏览器 UA（如 Chrome/130）**，否则前置 openresty 返回 402 拦截页（→ 见同族「:6524 伪 Referer+UA 网关绕过」条目）。
2. **所有 `POST /tools/_ajax/*` 走签名**：`encryValue = md5( host + "/tools/_ajax/" + Action + wi(encryKey) )`，`encryKey = 时间戳 + rand 串`，`wi(k)` 为 key 混淆（2→`B`、7→`G` 等，具体映射从 bundle 取）。缺签名/签名错 → 返回 `参数异常`。
3. `captchaGet` **必须带 `position`**（`register` / `login` / …，即当前路由名）。缺 position → 图片/secretKey/token 全为 null。

## 1. 取图：POST /tools/_ajax/captchaGet
```
POST https://<host>:6524/tools/_ajax/captchaGet
Content-Type: application/json
Referer: https://<host>:6524/
User-Agent: Mozilla/5.0 ... Chrome/130 ...

{"position":"register","encryKey":"<ts+rand>","encryValue":"<md5(host+/tools/_ajax/captchaGet+wi(encryKey))>"}
```
返回：
```json
{"code":"success","data":{
  "originalImageBase64":"iVBOR...(310x155)",
  "jigsawImageBase64":"iVBOR...(47x155)",
  "token":"dc1c54ac...（32 位 hex，含 'control channel' 字符样式）",
  "secretKey":"NfhbXUxifarp5q99",
  "capchaType":6}}
```
判据：`capchaType==6` 即滑块拼图（前端 `new Map([[6,"blockPuzzle"],[7,"clickWord"]])`）。

## 2. 求缺口 x（离线，无需交互）
拼图块 47x155，有效像素集中在 y≈114-150 一条 ~37px 带内（单凸块，不是文字）。**不要用 ddddocr/OCR**（无效）。
用 OpenCV 带 alpha 掩码的归一化相关匹配：
```python
import base64, io, cv2, numpy as np
def dec(b): return cv2.imdecode(np.frombuffer(base64.b64decode(b), np.uint8), cv2.IMREAD_UNCHANGED)
bg = dec(originalImageBase64)   # HxWx3 (或 x4)
jg = dec(jigsawImageBase64)     # HxWx4 (带 alpha)
alpha = jg[:,:,3]; m = alpha > 0
ys, xs = np.where(m); crop = jg[ys.min():ys.max()+1, xs.min():xs.max()+1]
mask = (crop[:,:,3] > 0).astype(np.uint8)*255
res = cv2.matchTemplate(bg[:,:,:3], crop[:,:,:3], cv2.TM_CCOEFF_NORMED, mask=mask)
_, score, _, (mx, my) = cv2.minMaxLoc(res)
gap_x = mx   # 实测 142，score 0.92~0.97 稳定
```
注意：`gap_x` 是拼图块**左上角**在背景图上的 x，直接作为 `x` 提交（不要再换算，换算是滑块拖动像素→背景像素时才需要）。

## 3. 提交：POST /tools/_ajax/captchaCheck
pointJson 加密（**注意与旧笔记的差异**）：
- 明文：`JSON.stringify({"x":gap_x,"y":5})`（紧凑、无空格；y 固定 5）
- 算法：**AES-ECB / PKCS7**，key = `utf8(secretKey)`（16 字节，secretKey 明文下发）
- 输出 base64 → 即 pointJson

```python
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
from cryptography.hazmat.primitives import padding
import base64, json
def aes_ecb_b64(plain:str, key:str)->str:
    p = padding.PKCS7(128).padder(); data = p.update(plain.encode())+p.finalize()
    e = Cipher(algorithms.AES(key.encode()), modes.ECB()).encryptor()
    return <REDACTED>(e.update(data)+e.finalize()).decode()
pointJson = aes_ecb_b64(json.dumps({"x":142,"y":5}, separators=(',',':')), secretKey)
# -> "+RXF/Xlsjlg4EL5XKmQBEw=="
```
```
POST https://<host>:6524/tools/_ajax/captchaCheck
{ "pointJson":"+RXF/Xlsjlg4EL5XKmQBEw==", "token":"<captchaGet 的 token>",
  "captchaType":"6", "position":"register", "encryKey":"...", "encryValue":"..." }
```
判据：`{"code":"success","data":{"token":"..."}}` → **验证码通过**；返回 `验证失败/坐标错误`（code 非 success）说明 gap_x 算错，重取图重算即可（一次失误换一张）。

## 4. 利用
- 滑块是注册 `save` / 登录前**唯一人机门槛**，绕过它即可脚本化批量走注册/登录前置。
- 注册契约（`/tools/_ajax/save`）字段：`parentName(代理名/sponsor)`、`loginName`、`loginPwd`、`realName`、`phone`、`validCode`、`captchaValidate`、`codePhotoKey`、`capchaType`、`captchaToken`、`deviceId` 等；**sponsor 校验在验证码之后**——不带有效验证码一律先回 `验证码已失效!请重新进行验证!`。所以顺序一定是：过验证码 → 过 sponsor/手机。
- 拿到会话后即可往资金面（代付/提现）推进。

## 5. 失败排查
| 现象 | 原因 |
|---|---|
| HTTP 402 拦截页 | 缺 Referer 或 UA |
| `参数异常` / token 为空 | 缺 position；或 encryValue 签名算错 |
| captchaCheck 恒失败 | y 不是 5 / JSON 带空格 / 用了 CBC+IV（本平台是 **ECB**，无 IV）/ gap_x 算错 |
| matchTemplate 报错 | jigsaw 是 4 通道，忘了带 alpha mask 或没裁到不透明包围盒 |

## 6. 与既有结论的差异（必读）
- 旧笔记 id=683 曾写 `pointJson = AES-CBC/PKCS7(..., iv=XwKsGlMcdPMEhR1B)` —— **本目标实测为 AES-ECB**，无 IV；按 ECB 才回 success。
- 旧笔记的「求解方向(未跑通)」在本条升级为已跑通：cv2 带 mask 的 TM_CCOEFF_NORMED 即可稳定出 gap_x。