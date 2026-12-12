# guest 订单 (email, order_password) 在线验证 oracle（无频控/无锁定）

## 原理
`GET /api/v1/guest/orders` 以 `Authorization: Guest base64url(email + "\n" + order_password)` 鉴权。服务端把 (email, order_password) 当作订单查询条件：
- 正确对 → 200 `{"status_code":0,"msg":"success","data":[{...订单...}],"pagination":{"total":1}}`
- 错误对（错口令/错邮箱）→ 200 `{"status_code":0,"msg":"success","data":[],"pagination":{"total":0}}`

两态均 HTTP 200 + success 信封、无任何错误提示、无邮箱存在性区分，仅 `pagination.total` 可区分 → 构成在线凭据验证 oracle。`order_password` 服务端仅强制 ≥6 位下限（用户下单表单自选），已知受害者 email 者可对 6 位纯数字（10^6 空间）等弱凭据做在线盲试，命中即验证口令并经订单 detail 端点读取 PII（金额/商品/状态）。

## 前置条件
1. 无需任何账号/登录态。
2. 需已知受害者 guest email（订单回执邮件泄露等场景）——oracle 对错 email 与错口令响应相同，无邮箱枚举能力。
3. 头构造：`Authorization: Guest base64url(email.toLowerCase() + '\n' + order_password)`。

## 复现步骤（本靶标自建测试单，email 换成目标受害者邮箱）

### 1) 阳性基线（正确对）
```bash
python3 -c "import base64;print('Guest '+base64.urlsafe_b64encode(('guest-oracle-7299@example.com\nTstOrc7299x').encode()).decode().rstrip('='))"
curl -sS -w '\ntime=%{time_total}s\n' 'https://laogou.org/api/v1/guest/orders?page=1&page_size=20' \
  -H "User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36" \
  -H "Authorization: <上一步输出>"
```
判据：`total":1` + data 里有订单（order_no/status/total_amount）。

### 2) 阴性（错口令）
同 email、口令换 `WrongPz999x` → `total":0`，t≈0.10s，同样 200 success 无错误提示。两态可区分 = oracle 成立。

### 3) 频控探针（判无频控门）
同邮箱错口令连续 8 发、间隔 2s（~16s 窗口）。全 200 total=0、时延 0.10~0.15s 无递增、无 429、无 retry-after/ratelimit 头、无锁定文案 → 窗口内无频控。

### 4) 失败锁定探针
8 连败后立即用正确对重发 → 仍 `total":1` 正常返回 = 无失败锁定；换邮箱也不受影响（非全局 IP 限速）。

## 失败常见原因
- 头格式不对（没换行符 / 用标准 base64 而非 base64url / email 未小写 / 末尾 = 未去除）→ 400「游客邮箱不能为空」。
- 换了目标站点（非同款 gin 商城栈）路由不存在 → 404 或 18B 拒绝，先按「200+status_code:401 文案=路由存在」的路由 oracle 判定。
- 探测中突然出现 429/retry-after → 目标启用了阈值高于 8 发/16s 的限速器，本结论的「无频控」仅在 8 发/16s 窗口内成立（诚实边界：更高阈值不能排除）。
- 邮箱本身不存在订单（而非口令错）也返回 total=0，无法区分——别把"口令对但无单"误读为口令错。