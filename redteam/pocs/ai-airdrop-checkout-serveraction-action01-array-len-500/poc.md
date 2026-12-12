# ai-airdrop.com /checkout/3 Server Action：$ACTION_0:1 数组长度无兜底 → 稳定 HTTP 500

## 一句话
Next.js App Router 结算 Server Action 的 multipart 表单由三部分构成：`$ACTION_REF_0`（空引用）、`$ACTION_0:0`（`{"id":"<40+hex>","bound":"$@1"}` 元数据）、`$ACTION_0:1`（绑定的商品 id 数组）。服务端把 `$ACTION_0:1` 当**单元素数组**拆包使用，**长度 ≠ 1 时抛出未处理异常**，返回常量 `500 / text/plain / 21B "Internal Server Error"`；长度 = 1 时正常建单（303 → 支付网关）。属参数长度校验 + 异常兜底缺失，非统一拦截层、非 info-expose。

## 前置条件
- 匿名可达（零 Cookie / 零账号）
- 每次请求前**现取 action id**：`GET /checkout/<slug>`，从隐藏域 `$ACTION_0:0` 的 JSON 里取 `id`（每次构建/重部署轮换，历史值必失效）
- 验证码：`GET /api/auth/captcha?purpose=order&id=<毫秒时间戳>` 取 PNG，OCR（ddddocr 实测稳定）
- curl 必须 `--noproxy '*'` 直连；建议 `-6 --interface` 每发换独立 IPv6 /128 规避「同一源 IP 15 分钟下单频控」；串行 1.5–2.5s
- 商品 slug/id 取目标站真实上架商品（本例 `/checkout/3`）

## 复现步骤

### 0) 取 action id 与基线形态
```
GET /checkout/3
→ 200，HTML 隐藏域：
   $ACTION_0:0 = {"id":"<40+位 hex，每构建轮换>","bound":"$@1"}
   $ACTION_0:1 = ["3"]
   页面标价 ¥730.00
```

### 1) 取验证码并 OCR
```
GET /api/auth/captcha?purpose=order&id=<ms>        Referer: https://<host>/checkout/3
→ 200 image/png → ddddocr → 4 位数字
```

### 2) 基线：数组长度 = 1，应正常建单
```
POST /checkout/3   Content-Type: multipart/form-data; boundary=----X
Referer: https://<host>/checkout/3
Origin:  https://<host>

--form '$ACTION_REF_0='
--form '$ACTION_0:0={"id":"<现取 action id>","bound":"$@1"}'
--form '$ACTION_0:1=["3"]'
--form 'customerEmail=<TEST_EMAIL>'
--form 'quantity=1'
--form 'captcha=<OCR 结果>'
--form 'paymentIntent=online:ownepay:alipay'
→ HTTP 303，Location: /api/pay/ownepay/submit?orderNo=<orderNo>&payType=alipay
   Set-Cookie: <订单访问 cookie>
```

### 3) 只读回读，确认基线真实落库（价格完整性基线）
```
GET /orders/<orderNo>    Cookie: <第 2 步下发的订单访问 cookie>
→ 200：商品单价 730.00 / 订单金额 730.00 / 购买数量 1
```

### 4) 变异：只改 $ACTION_0:1，长度 ≠ 1
同一表单、同一 action id、同一验证码形态，仅把该字段改为：
```
["3","4"]              → HTTP/2 500
[]                     → HTTP/2 500
["3","3"]              → HTTP/2 500
20 个 "3" 的超长数组    → HTTP/2 500
```
四组响应**逐字节相同**：`content-type: text/plain`、`content-length: 21`、`body="Internal Server Error"`，无 Location、无 Set-Cookie。

## 判据（须同时成立）
1. 基线（长度=1）→ 303，且能回读到真实订单（证明链路、验证码、action id、验证码均有效）
2. 变异（长度≠1）→ 500 / text/plain / 21B 常量正文，无堆栈、无字段名、无路径
3. **同源先崩后成**：同一出口 IP 先发 `["3","3"]`（500），30s 后发 `["3"]`（303 成功）→ 排除「下单过于频繁」频控/封禁
4. 跨源复现：换 IPv6 /128 发 `["3","4"]` 与 `["4","3"]` 均 500 → 与出口源、元素顺序无关
5. 未落库核对：走订单查询入口，先做阳性对照（已知成功单的邮箱 + 查询口令 → 命中订单详情）证明查询通路有效，再用 500 组邮箱查询 → 全部查无/凭据无效 ⇒ 异常发生在写库前或事务已回滚

## 边界（不要夸大）
- 500 体只有 21B 常量文本：**无堆栈/路径/版本/字段名泄露**（info-expose 阴性）
- 不产生脏订单、不影响他人请求（每次仅自身请求失败）
- 价格完整性阴性：唯一成功的变异 `["4"]` 落库金额 150.00（商品 4 自身真实价），`["999999"]` 被存在性校验拦成「商品不存在或已下架」；**不存在价格篡改/零元成单**
- 因此定级 low（输入校验 / 异常兜底缺陷）

## 失败常见原因
- 抄死 action id：每构建/重部署轮换 → 必须现取；旧 id 会返回 404/400/500 各种形态，不可当成本漏洞
- 验证码复用：挑战 cookie 一次性且有 TTL → 每发重新取图；OCR 失败先调预处理阈值
- 用 text/plain 或 urlencoded 提交 → Server Action 必须 `multipart/form-data` 且字段名带 `$` 前缀，且不能漏 `$ACTION_REF_0` 空字段
- 走平台/本机 mitm 代理 → 响应被改写或 TLS EOF，得到全阴性 → 一律 `--noproxy '*'`
- 同 IP 连发 → 「15 分钟下单频控」把 303 变成拦截页，误判为缺陷 → 换 IPv6 /128 或串行等待
- 商品下架/改价 → 先确认该 slug 能正常成单，再谈参数变异

## 证伪条件
对同参重放返回 303 并落库订单；或 500 体出现堆栈/字段级报错；或同源随后 `["3"]` 也被拦 → 本结论作废。实测三项均相反。