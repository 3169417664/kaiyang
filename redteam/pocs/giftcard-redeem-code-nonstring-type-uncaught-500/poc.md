# 礼品卡兑换接口 code 字段非字符串类型未校验 → 未捕获异常 500

## 一、适用与前置

- 目标：Django + DRF 自研钱包/礼品卡 API，端点 `POST /api/wallet/gift-cards/redeem/`（同类站点常见 `/api/wallet/giftcard/redeem`）。
- 需要任意普通 store realm 的 access JWT（多数站点可自助注册取得）；无需 Turnstile、无需 CSRF token。
- 全程直连：`curl --noproxy '*'`，桌面 Chrome UA（如 Chrome/131），串行间隔 ≥4s（Cloudflare 边缘会限速）。
- 只读验证，不重复轰炸；每次只发 1 个请求，观察后即停。

## 二、复现步骤（4 发定性）

```bash
T=https://<target>
TK='<普通 store realm access JWT>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
H=(-H "Authorization: Bearer $TK" -H 'Content-Type: application/json' -H 'Accept: application/json' -A "$UA")

# 1) 端点自描述：确认端点真实 + body 只有 code 一个业务字段
curl -sS --noproxy '*' -X OPTIONS "$T/api/wallet/gift-cards/redeem/" "${H[@]}" -D - 

# 2) 阳性对照：格式合法但不存在的字符串码 → 期望结构化 404
curl -sS --noproxy '*' -X POST "$T/api/wallet/gift-cards/redeem/" "${H[@]}" \
  -d '{"code":"GP-ABCD-EFGH-IJKL"}' -w '\n%{http_code} %{size_download}\n'

# 2b) 阳性对照：缺字段 → 期望结构化 400
curl -sS --noproxy '*' -X POST "$T/api/wallet/gift-cards/redeem/" "${H[@]}" \
  -d '{}' -w '\n%{http_code} %{size_download}\n'

# 3) 决定性：code 改非字符串（整数 / 数组 / 对象），期望都被 400 拒绝
for B in '{"code":123456}' '{"code":["GP-ABCD-EFGH-IJKL"]}' '{"code":{"x":"GP-ABCD-EFGH-IJKL"}}'; do
  curl -sS --noproxy '*' -X POST "$T/api/wallet/gift-cards/redeem/" "${H[@]}" \
    -d "$B" -w '\n%{http_code} %{size_download}\n'
done

# 4) 副作用核对：余额前后一致 + 匿名仍被拒
curl -sS --noproxy '*' "$T/api/wallet/balance/" -H "Authorization: Bearer $TK" -A "$UA"
curl -sS --noproxy '*' -X POST "$T/api/wallet/gift-cards/redeem/" \
  -H 'Content-Type: application/json' -d '{"code":123456}' -w '\n%{http_code}\n'
```

## 三、判据

- 成立：字符串码走 404（无效码）/ 400（缺字段）的**结构化业务分支**，而同一 token、同一端点仅把 `code` 换成整数/数组/对象即返回 500（典型为 Django 默认 145B `Server Error (500)` 页）⇒ 视图中存在未捕获异常，输入类型校验缺失。
- 不成立：非字符串也返回 400（已有类型校验）；或返回 500 但响应体含完整栈/路径（那是另一类信息泄露，需单独定级）。
- 假阴性排查：401 = token 缺失/过期；403 + `Just a moment` = Cloudflare 挑战，换出口重测；404 且返回 SPA 页面 = 打错前缀（该站 API 可能另有统一前缀）。

## 四、影响边界（如实，不夸大）

- 成立部分：认证用户可对 `code` 字段投任意非字符串类型，使视图抛未捕获异常（每次 1 个 500，无副作用）。
- 未成立部分：未取得任何余额、未读到他人数据、未绕过鉴权（匿名仍 401）、未造成拒绝服务（单请求即返回，未观测服务不可用）。
- 结论定位：该端点的健壮性缺陷，不构成发卡/造余额通道；不要把它写成「可刷余额」或「DoS」。
- 关联结论（同端点）：无效码统一 404、无多态 oracle；mass assignment 无效；订单号不可当码用；`/api/wallet/gift-cards/` 与 `/api/wallet/` 均 404。因此「券码→余额」在无真实码前提下原理不通，不是被墙。