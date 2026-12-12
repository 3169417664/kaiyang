# 注册接口图形验证码纯前端生成 → 服务端仅做 ^\d{3}$ 格式校验

## 适用面
任一"注册页有图形验证码、但脚本能直接过"的站点。目标是把结论从"可 OCR 绕过"升级为"服务端根本没有这个控制"：
必须同时拿到 ① 前端答案生成与比对逻辑、② 服务端不存在挑战/核对接口、③ 服务端逐值矩阵只做格式校验。三缺一都不成立。

## 前置
- 零账号 / 零 Cookie / 零 Token
- 直连：`curl --noproxy '*'`（平台 mitm 代理会改写响应 → 全阴性假结论）
- 串行 ≥13s（该站按 IP 有频控）
- device_id 必须带平台前缀 `<platform>:<id>`（web:<32位hex> / android:<8-80位字母数字->）；裸 32 位 hex 会被 400 device_id_required 挡掉，容易误判为"注册接口不可用"

## 步骤 1：前端取答案生成逻辑（决定性证据）
1) 从注册页 HTML 里取 chunk 名，或直接试 `/assets/chunks/Register-<hash>.js`
2) grep 关键字：`Math.random` / `图形验证码` / `aria-label`

实测原文：
```js
w=()=>String(Math.floor(100+Math.random()*900))                    // 本地生成 100~999 三位随机数
[O,k]=useState(()=>w())                                           // O=答案，渲染在 aria-label=`刷新图形验证码` 的按钮文字里
if(!/^\d{3}$/.test(E)||E!==O){U(`图形验证码错误`),X();return}        // 纯本地字符串比对
X=()=>{k(w()),D(``)}                                              // 刷新=本地重算
```

提交体字段（无 captcha_id / ticket / uuid / 挑战号）：
```json
{"phone":"<未注册号>","password":"Test123456","pay_password":"123456","code":"<被测值>","invite_code":"","device_id":"web:<32位hex>"}
```

3) APK 内嵌 H5 同逻辑复核：`apk/assets/public/assets/Register-legacy-*.js` → `/^\d{3}$/.test(P)&&P===M` … `"图形验证码错误"`
   ⇒ 答案从不离开浏览器，也不存在任何服务端参与。

## 步骤 2：证明服务端不存在图形码接口（三态基线）
```
GET /api/auth/captcha            → 404 | 18B | "404 page not found"
GET /api/captcha                 → 404 | 18B
GET /api/common/captcha          → 404 | 18B
GET /api/captcha/generate        → 404 | 18B
GET /api/auth/captcha/generate   → 404 | 18B
GET /api/verify/code             → 404 | 18B
GET /api/auth/verify-code        → 404 | 18B
```
对照（缺一不可）：
- 不存在基线：`GET /api/__nope_zz123` → 404 | 18B
- 存活基线：`GET /api/dramas?size=1` → 200 | 465B
⇒ 没有"服务端产生挑战 → 客户端带回核对"的环节，图形码是纯前端 UI。

## 步骤 3：逐值矩阵证明只校验格式（核心判据）
```
POST /api/auth/register   Content-Type: application/json
{"phone":"<未注册号>","password":"Test123456","pay_password":"123456",
 "code":"<被测值>","invite_code":"","device_id":"web:0123456789abcdef0123456789abcdef"}
```
| code | 响应 | 解读 |
|---|---|---|
| "000" | 403 / 99B 业务围栏文案 | 任意三位数字即穿过格式层（注意：000 绝不是前端算出的答案） |
| "123" | 403 / 99B 同上 | 同上 |
| "1234" | 400 / 33B `{"error":"图形验证码错误"}` | 仅长度不符 |
| "12345" | 400 / 33B 同上 | 仅长度不符 |
| "abc" | 400 / 33B 同上 | 非数字 |
| "" | 400 / 24B `{"error":"参数错误"}` | 必填 |

判据：三位数字全部落到"下一层"，非三位数字全部被 captcha 文案拦下 ⇒ 服务端只执行 `^\d{3}$`，答案正确性从不参与判定。

## 步骤 4：别把下一层的拦截误判成 captcha（最常见的假结论）
本例下一层是地理围栏：
- 经 CF 边缘 → 403 / 99B「当前网络暂不支持注册，请使用中国内地、澳门或台湾网络后再试」
- 直连源站（`--resolve <host>:443:<origin_ip>` + `-H 'Host: <host>'`）→ 逐字节相同 403 / 99B，`server: nginx/1.24.0 (Ubuntu)`
- 叠加 `CF-IPCountry: CN` / `X-Forwarded-For` / `X-Real-IP` / `CF-Connecting-IP` / `Client-IP` → 仍 403 / 99B
- device_id 换 `android:abc12345xyz`、invite_code 换 `ABC123` → 仍 403 / 99B
⇒ 围栏按 **TCP 对端 IP** 判定，HTTP 请求属性不可控。此时"captcha 失效"不能等价为"可批量注册"。

## 失败时的常见原因
- 只看前端代码就下结论：必须补服务端逐值矩阵，否则分不清"前端有按钮"和"服务端无校验"
- 把 403 业务文案当成 captcha 拒绝：先看 code 位是否已被接受（本例 code 层已过）
- device_id 缺平台前缀 → 400 device_id_required（误判为"注册接口不可用"）
- 裸 IP / 假 Host 直连 → 落默认 vhost，看不到真实分支
- 走代理 → 响应被改写，全阴性

## 证伪条件
若 code="000" 返回"图形验证码错误"（而不是下一层业务/围栏分支），或存在任一能把服务端产生的挑战返回客户端再核对的接口（如 /api/auth/captcha 回 200 + captcha_id），则本条不成立。