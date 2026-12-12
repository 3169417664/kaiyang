# ac-checker v1 :8789 渠道族逐路由挂载不一致：ph-link / paypal-vip / paypal-uk 的服务令牌门未前置

## 0. 一句话结论

同一实例同一批渠道适配器，**5 条正确前置服务令牌门、3 条完全没挂**。判据不看文档、只看零凭据空体 `{}` 的响应形态：

- `401 / 31B {"ok":false,"reason":"invalid"}`（或 `401/200B reason=unauthorized`）= 守卫在位；
- `400 + 业务 schema`（`missing token` / `invalid-token-format`）= **穿透守卫进入业务参数校验，守卫漏挂**；
- `404 / 55B {"error":"not found","path":...}` = 路由不存在（负控）。

三条漏挂路由：`/api/v1/ph-link`（400/177B）、`/api/v1/paypal-vip`（400/111B）、`/api/v1/paypal-uk`（400/111B）。
且携带任意错误 Bearer（`zz_wrong_svc_9f3a`）时响应与不带该头**逐字节相同** ⇒ 入口处根本没有执行令牌校验。

这是同生态第三次实证「渠道族逐路由挂载不一致」（另两次为同族 8788 实例的 15 渠道中 8 个漏挂），指向模板级缺陷。

## 1. 前置条件

- 目标 HTTP 明文高位端口可达（本例 ac-checker v1 独立实例，与 cha 同代同构）。
- 零 Cookie / 零 Authorization / 零 `?key=`，**不需要真实 AC token**（全程只用非 JWT dummy 串）。
- 全程 `curl --noproxy '*'` 直连；串行间隔 ≥1.2s；只发空体 `{}`。
- 先取 `/api/v1/docs` 确认这批路由确实声明了服务令牌门（用于把「漏挂」与「本来就不需要鉴权」区分开）。

## 2. 复现步骤

### 2.1 文档口径（判定「本应挂门」的依据）

```bash
curl -sS --noproxy '*' "http://<HOST>:8789/api/v1/docs" -o docs.json -w '%{http_code} %{size_download}B\n'
python3 - <<'PY'
import json
d = json.load(open('docs.json'))
for p, v in d.get('endpoints', d.get('paths', {})).items():
    if any(k in p for k in ('ph-link', 'paypal-vip', 'paypal-uk', 'gopay', 'gcash', 'sp-pay')):
        print(p, '|', str(v.get('auth'))[:160])
PY
```

实测（47 端点蓝图，31,149B）：

```
/api/v1/ph-link    auth="Authorization: Bearer <ph_link_service_token | ph_link_business_token> 或 ?key=<token>"，body.token="AC token (必填)"
/api/v1/paypal-vip auth="二选一: Bearer <paypalvip_service_token / paypalvip_business_token / CDK> | 自带 proxy (TR 出口) 免鉴权"
/api/v1/paypal-uk  auth="二选一: Bearer <paypaluk_service_token / paypaluk_business_token / CDK> | 自带 proxy (GB 出口) 免鉴权"
```

⇒ 三条都声明了服务令牌门；本次提交体均不含 `proxy` 字段，按文档必须走 Bearer 分支。

### 2.2 双态基线（必做，否则无法区分「漏挂」与「路由不存在」）

```bash
# 阳性基线：同站已知正确挂载的渠道
curl -sS --noproxy '*' -X POST "http://<HOST>:8789/api/v1/paypal" -H 'Content-Type: application/json' -d '{}' -w '\n%{http_code} %{size_download}B\n'
#   期望 401 / 31B {"ok":false,"reason":"invalid"}

# 阴性基线：不存在的路由
curl -sS --noproxy '*' -X POST "http://<HOST>:8789/api/v1/zz-nonexist-9f3a" -H 'Content-Type: application/json' -d '{}' -w '\n%{http_code} %{size_download}B\n'
#   期望 404 / 55B {"error":"not found","path":"/api/v1/zz-nonexist-9f3a"}
```

### 2.3 六渠道族 8 条空体矩阵（核心证据）

```bash
for c in gopay gopay/stream gcash gcash-check sp-pay ph-link paypal-vip paypal-uk; do
  printf '%-14s ' "$c"
  curl -sS --noproxy '*' -m 12 -X POST "http://<HOST>:8789/api/v1/$c" \
    -H 'Content-Type: application/json' -d '{}' \
    -w '|%{http_code} %{size_download}B\n' | tr '\n' ' '; echo
  sleep 1.2
done
```

实测结果：

| 路由 | 状态码 / 长度 | 响应要点 | 判定 |
|---|---|---|---|
| /api/v1/gopay | 401 / 31B | `{"ok":false,"reason":"invalid"}` | 守卫在位 |
| /api/v1/gopay/stream | 401 / 31B | 同上，无任何 SSE 帧 | 守卫在位 |
| /api/v1/gcash | 401 / 31B | 同上 | 守卫在位 |
| /api/v1/gcash-check | 401 / 200B | `reason=unauthorized`，`message="管理员模式需要 AUTH_TOKEN 或 GCash 服务/商务 token"` | 守卫在位 |
| /api/v1/sp-pay | 401 / 31B | 同上 | 守卫在位 |
| **/api/v1/ph-link** | **400 / 177B** | `{"ok":false,"reason":"bad-request","retryable":true,"error":"missing token","amount_total":null,"session_id":"","request_id":"req_43bfe8b0867d61c1","duration_ms":0}` | **漏挂** |
| **/api/v1/paypal-vip** | **400 / 111B** | `{"ok":false,"reason":"bad-request","error":"missing token","request_id":"req_8b0bbfe00645097f","duration_ms":0}` | **漏挂** |
| **/api/v1/paypal-uk** | **400 / 111B** | 同形（request_id 不同） | **漏挂** |

### 2.4 再推进一层：请求已进入业务 token 格式校验

```bash
curl -sS --noproxy '*' -X POST "http://<HOST>:8789/api/v1/ph-link" -H 'Content-Type: application/json' \
  -d '{"token":"zz_dummy_not_a_jwt"}' -w '\n%{http_code} %{size_download}B\n'
```

实测：`400 / 274B`

```json
{"ok":false,"reason":"invalid-token-format","retryable":false,
 "message":"token 格式不合法, 需要 JWT 格式 (eyJ 开头).",
 "error":"token 格式不合法: 需要 JWT (eyJ 开头)",
 "amount_total":null,"session_id":"","request_id":"req_8e2275d8c12b797b","duration_ms":0}
```

对 `paypal-vip` / `paypal-uk` 同样提交该 dummy token → `400 / 144B`，`error="token 格式不合法: 需要 JWT (eyJ 开头)"`。
⇒ 请求不仅穿过入口，还在业务层继续推进了一层（先判 token 缺失，再判 token 格式），全程无 401、无 `WWW-Authenticate`、无 unauthorized 文案。

### 2.5 服务令牌头无效差分（决定性判据）

```bash
curl -sS --noproxy '*' -X POST "http://<HOST>:8789/api/v1/paypal-uk" \
  -H 'Content-Type: application/json' -H 'Authorization: Bearer zz_wrong_svc_9f3a' -d '{}' \
  -w '\n%{http_code} %{size_download}B\n'
```

实测：`400 / 111B`，与**不带** Authorization 的响应字段、文案、长度完全一致；`ph-link` 同样一致（400/177B）。
⇒ 若服务令牌门在位，错误的 Bearer 应回 `401/unauthorized`（对比同实例 `gcash-check` 的 `reason=unauthorized`）。该头对结果零影响 ⇒ 三条路径入口处未执行服务令牌校验。

## 3. 判据速查（三组互斥，排除两种替代解释）

| 组 | 形态 | 说明 |
|---|---|---|
| 阳性对照（守卫在位） | `401/31B reason=invalid`；`gcash-check 401/200B reason=unauthorized` | 同站 5 条渠道，同一时刻 |
| 阴性对照（路由不存在） | `404/55B {"error":"not found","path":...}` 原生模板 | 排除「路由没注册」 |
| 缺陷组（漏挂） | `400 + 业务必填字段/格式文案`（`missing token` → `invalid-token-format`） | 排除「全站统一放行」 |

其他同族对照（证明「逐路由挂载」是这个生态的模板级问题）：8788 实例 15 渠道中 8 个漏挂；本条 8789 实例 8 条渠道族中 3 条漏挂。

## 4. 失败时的常见原因

- **只跑单条路由就下结论**：必须同实例同时跑完整矩阵，`400` 与 `401` 的对照才有说服力。
- **空体 `{}` 换成带业务参数**：400 可能来自参数校验而非守卫漏挂，证据链失效；只发 `{}`。
- **忘了文档口径**：不先取 `/api/v1/docs` 确认该路由声明了服务令牌门，就不能说「漏挂」——只能说「未鉴权」。
- **拿 `404` 当漏挂**：`404/55B` 是原生 not-found 模板，属负控。
- **走 mitm 代理**：平台代理会改写响应/返回空体，误判成 401 或超时 → 必须 `--noproxy '*'`。
- **SSE 路由用状态码判定**：`gopay/stream` 若握手成功会先发头，鉴权结论只能看帧；本例直接 401 无帧，是干净的正控。

## 5. 影响与边界

- 影响：三条均为支付/提链渠道（ph-link = 菲律宾直卡提链，paypal-vip = 土耳其 `cs_live_` 通道，paypal-uk = 英国 `cs_live_` 定向提链），文档明确各自有独立代理池、独立并发信号量、独立 CDK 配额。服务令牌门缺失意味着任何匿名者都能把请求推进到 AC token 校验层，一旦持有或猜到任一有效 AC token 即可**零成本占用这三条通道的独立资源并生成真实支付长链**（直供兑换凭证/账号凭据面）。
- 边界：本轮未取得任何支付链接、`session_id`、账号或金额字段（`amount_total=null`、`session_id=""`），未提交任何格式合法的 AC JWT，未进入支付业务流。按「鉴权控制缺陷、业务层可达」定 medium。
- 修复建议：把服务令牌校验上移到路由注册处的统一中间件，覆盖 `/api/v1/{channel}` 全族；对 `proxy` 免鉴权分支做严格字段校验（仅当 body.proxy 结构合法时才跳过）；加启动期断言——docs 中声明 `auth` 的路由若未挂守卫即拒绝启动。