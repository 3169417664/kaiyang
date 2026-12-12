# 登录图形验证码：两步取图 + tesseract 多阈值投票全自动过闸

> 姊妹实例：hwaitool.net 用同一套 `bebei_captcha_<purpose>` 挑战 Cookie 与 `/api/auth/captcha` 两步协议，那条用 ddddocr（kb `hwaitool.net-api-auth-captcha-两步取图协议-5-位-png-ddddocr-4-4`，id 27864）。
> 本条是另一个部署（bei-bei.shop），工具链换成 tesseract 投票，并补了两块那条没有的内容：**Next-Action RSC 直调的真伪判据** 与 **Host 尾点分支不可用的负结论**。换目标时先按 §0 核对指纹，别假设同一模板就一定同字段集。

## 结论

认证面唯一的人机验证控制 = 320x112、5 位字母数字 PNG，无噪点、无干扰线。
取图是两步契约（缺任一步拿不到图）。OCR 离线可稳定出码（实测命中约 5/6），
提交后**服务端确实判码为真**并继续进入口令校验（返回凭据级错误 `login_invalid`），
因此人机校验对自动化完全失效。唯一残余防护是按源 IP 的粗粒度失败限流（约 7 次 / 15 分钟窗口）。

## 0. 前置与指纹核对

- `curl`、`python3` + Pillow/numpy、`tesseract 5.x`
- 零账号、零 Cookie 起步
- **必须直连**：`curl --noproxy '*'` / `requests(trust_env=False)`；平台 mitm 代理对该域 TLS 握手 EOF，会给出全阴性假结论
- 指纹四条，全中才是本打法：
  1. `GET /login` 表单里出现 `<input type="hidden" name="$ACTION_ID_<40位hash>"/>`（Next.js Server Action）
  2. `HEAD /api/auth/captcha?purpose=login` 回 `x-captcha-server-time` 响应头
  3. `GET /api/auth/captcha?purpose=login&id=<time>_<32hex>` 回 `image/png` 且 `Set-Cookie: bebei_captcha_<purpose>=<JWT>`
  4. 挑战 Cookie 的 payload 是 base64url 明文 JSON，含 `challengeId` / `codeDigest` / `purpose` / `version`

字段集与模板实现可能不同（本实例 login 表单为 `login` / `password` / `rememberLogin` / `captcha`；
姊妹实例 hwaitool.net 另有 `agentCode=hw` / `agentDomainMode=1`）。**每次都要从 HTML 现抄字段名与 action id。**

## 1. 取图（两步契约）

```
GET /login HTTP/2
Host: <HOST>
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36
（-c jar.txt 建 cookie jar；该步不返回 Set-Cookie）
```
→ 200，表单含 `$ACTION_ID_<hash>`。

```
HEAD /api/auth/captcha?purpose=login&clock=<18字节随机hex> HTTP/2
Host: <HOST>
Referer: https://<HOST>/login
Origin: https://<HOST>
（-b jar -c jar）
```
→ 200，响应头 `x-captcha-server-time: <毫秒>`（无 body）。

```
GET /api/auth/captcha?purpose=login&id=<上一步时间>_<同一clock> HTTP/2
Host: <HOST>
Accept: image/*
Referer: https://<HOST>/login
Origin: https://<HOST>
（-b jar -c jar）
```
→ 200 `content-type: image/png`，实测 16168 字节，`PNG image data, 320 x 112, 8-bit/color RGBA`
→ `Set-Cookie: bebei_captcha_login=<JWT>`

**坑**：直接 GET（跳过 HEAD）会 400「Captcha image unavailable」；`id` 前缀必须用服务端时钟，用本地时间拿不到图。

## 2. OCR（tesseract 多阈值投票，等价实现）

思路：把半透明 PNG 合成到白底 → 灰度 → 多档阈值二值化 → 多 psm 各识别一次 → 取 5 位众数。
八档阈值 90/100/115/130/145/160/175/190 × psm 7/8/13 = 24 次投票，
字符白名单对齐前端 pattern：`2346789ABCDEFGHJKMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz`。

```python
# pip install pillow numpy
import subprocess, tempfile, os, collections
from PIL import Image
import numpy as np

WHITELIST = "2346789ABCDEFGHJKMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz"
THRESHOLDS = (90, 100, 115, 130, 145, 160, 175, 190)
PSMS = (7, 8, 13)

def ocr_vote(png_path, workdir="/tmp/capocr"):
    os.makedirs(workdir, exist_ok=True)
    im = Image.open(png_path).convert("RGBA")
    bg = Image.new("RGBA", im.size, (255, 255, 255, 255))
    flat = Image.alpha_composite(bg, im).convert("L")
    arr = np.array(flat)
    votes = collections.Counter()
    for t in THRESHOLDS:
        bw = Image.fromarray(((arr > t) * 255).astype("uint8"))
        p = os.path.join(workdir, f"cap_{t}.png")
        bw.save(p)
        for psm in PSMS:
            r = subprocess.run(
                ["tesseract", p, "stdout",
                 "--psm", str(psm),
                 "-c", f"tessedit_char_whitelist={WHITELIST}"],
                capture_output=True, text=True)
            s = "".join(r.stdout.split())
            if len(s) == 5:
                votes[s] += 1
    return votes.most_common(1)[0][0] if votes else None

print(ocr_vote("cap.png"))
```

实测：`cap_c1.png` → `ndxqh`（21 票中 14 票一致，次选 `ndxgh` 7 票）；冒烟图 → `xvy3q`。

## 3. 提交（Server Action multipart）

```
POST /login HTTP/2
Host: <HOST>
Content-Type: multipart/form-data; boundary=----WebKitFormBoundaryXXXXXXXX
Origin: https://<HOST>
Referer: https://<HOST>/login
Cookie: bebei_captcha_login=<上一步 JWT>

$ACTION_ID_<hash>=（空值，字段名带 $ACTION_ID_ 前缀）
login=<用户名>
password=<口令>
captcha=<OCR 结果>
rememberLogin=
```

实测：`HTTP/2 303`，`Set-Cookie: bebei_captcha_login=; Max-Age=0`（挑战被消费），
`Location: /login?error=login_invalid`，该页文案「用户名、邮箱或密码错误」。

L3 直调等价路径：`POST /login` + 头 `Next-Action: <40位action id>`，表单字段平铺。
响应不是 303 而是 200 + `x-action-redirect: /login?error=captcha_required;push` 这类头，判据看同一个 error 值。

## 4. 判据（三态分叉，缺一不可）

| 变量 | 期望结果 | 含义 |
|---|---|---|
| OCR 码正确 + 任意错误口令（带挑战 Cookie） | `303 → /login?error=login_invalid`，挑战 Cookie `Max-Age=0` | **码关已过**，错在口令 |
| 省略 captcha / captcha 空 / captcha=ZZZZZ | `303 → /login?error=captcha_required` | 门存在且在凭据校验之前 |
| 带挑战 Cookie 但码值不对 | `303 → /login?error=captcha_invalid` | 码值被判错 |

只有出现 `login_invalid` 才说明 OCR 码被服务端判为正确；**只看 HTTP 200/303 不能作为判据。**

### 排除边缘层无差别伪 200

- `POST /login` 带 `Next-Action: 0000000000000000000000000000000000000000` → `400 30B「Invalid Server Action request.」`
- 正确 action id + 空 body → `500`，RSC 错误帧 `1:E{"digest":"3501726025"}`
- 正确 action id + 平名字段（非 multipart 契约）→ 500（参数绑定不匹配）

这组对照证明响应来自 Next.js 业务分发器而非 Cloudflare 统一拦截层，
所以上面的 `303 / captcha_required` 是真业务判定，不是边缘伪造。

## 5. 残余防护与天花板

- 限流**只按源 IP**，约第 7 次失败触发 15 分钟窗口：`303 → /login?error=login_rate_limited`，
  文案「登录尝试过多，请 15 分钟后再试」；该分支不消费挑战 Cookie。
- 实测节奏：有效提交 7 次，其中 5 组落到凭据层（admin/admin123、administrator/administrator、
  administrator/123456、root/root 均 `login_invalid`），第 7 次起被限流。
- 成本量化：一张码 = 2 次 HTTP + 1 次本地 OCR，实测命中约 5/6；
  受限于 IP 而非码值难度 ⇒ **换出口 IP / 分布式即可线性放大**，构成可规模化的凭据填充面。

## 6. 已证否（避免误报）

- **不存在「cookie 存在即过」**：`Cookie: bebei_captcha_login=1` + `captcha=ABCDE` → `captcha_invalid`；
  服务端校验 JWT 内 `codeDigest` 真值，不是存在性判断。
- `Cookie=abc123` / `Cookie=%7B%22ok%22%3Atrue%7D` / `Cookie=true;bebei_captcha_checkout=1` → 均被限流覆盖，无法再分离判据。
- **未取得任何会话**：5 组常见弱凭据在该入口全部 `login_invalid`，未出现 `bebei_admin_session`。
  本条成立的证据是「人机校验被自动化稳定通过」，不是「账号被登入」——报告时不要夸大。

## 7. 边界与负结论（换域名前先读这段）

- **只有原生域 `bei-bei.shop` 可用**。用 Host 尾点分支（`beibeichongzhi.com.`）时：
  - 登录表单 POST 三态（无码/空码/错码）一律 500 `21B Internal Server Error`，且带完整应用安全头 ⇒ 源站返回，不是边缘；
  - 把 Origin 改写成 `https://beibeichongzhi.com.` 后变 404（7355B）；
  - ⇒ 尾点分支的 Server Action 分发/来源校验不匹配，**不要在这个分支上重试**，换回原生域。
- 管理面 `/admin`、`/admin/login`、`/admin/agents`、`/admin/dashboard`：
  原生域 → 应用 404（33815B Next 错误页）；尾点分支 → Cloudflare 边缘 403（553B 纯 CF 页）⇒ 管理面在边缘被拦，不可达（未验证源站直连）。
- `robots.txt` 暴露：`Disallow /admin/ /api/ /pay/ /payment/ /orders/ /account/ /recharge/`；
  `Allow /api/v1/public/products、/user/api/index/commodity`（后续可从这里找匿名面）。

## 8. 常见失败原因

- 跳过 HEAD 直接 GET → 400「Captcha image unavailable」，误判为「取图被封」
- `id` 前缀用本地时间而不是 `x-captcha-server-time` → 无图或被拒
- 取图与提交不用同一个 Cookie jar → 挑战对不上 → `captcha_required`
- 同一张码重复提交 → 已被消费（`Max-Age=0`），必须重新取图
- `$ACTION_ID_<hash>` 写死旧值（随构建轮换）→ 400/500，误判为「接口挂了」
- 漏 `Origin` / `Referer` → 同源校验拒绝
- 走 mitm 代理 → TLS EOF，得到全阴性假结论
- 同一 IP 猛打 → 先撞 `login_rate_limited`，把「码不对」误判成「过不去」
- 换到 Host 尾点分支 → 500/404，见 §7

## 9. 证据落盘（原任务）

`/root/artex/data/tasks/221/i90515/login_cap/`：
`getcap.sh` / `ocr.py` / `try_login.sh` / `cap_c1.png` / `jar_c1.txt` / `p1.hdr` / `h_w*.hdr` / `weak.log`