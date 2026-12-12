# ai-airdrop.com /api/pay/ownepay/notify 零鉴权订单存在性 oracle + 可复现 502

## 0. 一句话
支付回调 `POST /api/pay/ownepay/notify` 在**验签之前**先按 `out_trade_no` 查订单：订单存在 → 处理分支崩溃，返回 `HTTP/2 502`（`ai-airdrop.com | 502: Bad gateway`，6403–6406B，约 3.3s）；订单不存在 → `400` / 4B `fail`。由此得到零凭据、可批量、二值稳定的订单号存在性 oracle；对任意存在的订单号重复请求即可稳定复现源站 502。

## 1. 前置条件
- `https://<target>`（Next.js 前端 + 独立支付回调路由；epay/EasyPay 参数族：`pid`、`out_trade_no`、`trade_no`、`trade_status`、`sign`、`sign_type`）。
- 零 Cookie / 零 Token / 零商户密钥。
- `curl -sS -k --noproxy '*'` 直连；串行 ≥3s（502 分支本身约 3.3s）。
- 一个真实存在的 `out_trade_no`（可从分享链接/客服/订单页获得；格式示例 `<前缀><日期><随机>`）。

## 2. 复现步骤

### 步骤 0：阴性基线（不存在但同格式的单号）
```bash
H='https://<target>'
curl -sS -k --noproxy '*' -X POST "$H/api/pay/ownepay/notify" \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-binary 'pid=1000&out_trade_no=BB2099010100000000C00F00-a1000000000&trade_status=TRADE_SUCCESS&sign=00000000000000000000000000000000&sign_type=MD5' \
  -w '\n[http=%{http_code} %{size_download}B %{time_total}s]\n'
```
期望 `400` / 4B / `fail`。

### 步骤 1（主判据）：存在单号
```bash
curl -sS -k --noproxy '*' -X POST "$H/api/pay/ownepay/notify" \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-binary 'pid=1000&out_trade_no=<真实存在的单号>&trade_status=TRADE_SUCCESS&sign=00000000000000000000000000000000&sign_type=MD5' \
  -w '\n[http=%{http_code} %{size_download}B %{time_total}s]\n'
```
命中：`HTTP/2 502`、6403–6406B、约 3.3s，body 为网关 502 页 `ai-airdrop.com | 502: Bad gateway`。

### 步骤 2：剥离变量，证明分裂点在验签前
逐项裁剪请求体，观察 400/502 分界：
| 请求体 | 结果 |
|---|---|
| 仅 `pid` | 400 `fail` |
| 仅 `sign` | 400 `fail` |
| 完整参数但 `sign` 为 32 个 0 | 400 `fail` |
| 完整参数但**去掉 sign** | **502** |
| 完整 epay 参数 + 正确 `trade_status` + 原 sign | **502** |

结论：只要 `out_trade_no` 命中真实订单，无论签名对错都进 502 分支 → 订单查询发生在验签之前，502 与签名无关。

### 步骤 3：批量判定（可选，控制速率）
对候选单号逐个发步骤 1 的请求，按 `502 vs 400/fail` 二值判定是否存在；单号之间 ≥3s，避免把 502 叠成源站压力。

## 3. 判据
1. 真实 `out_trade_no` → 502 / ~6.4KB / ~3.3s，body 为网关 502 页；
2. 同格式随机 `out_trade_no` → 400 / 4B `fail`；
3. 去掉 `sign` 仍 502（存在单号）→ 证明验签前分裂；
4. 重复 3 次结果稳定（502 可复现，不是偶发）。

## 4. 影响
- 零凭据枚举有效订单号（结合单号格式前缀可缩小空间），为后续订单详情/退款类接口提供目标。
- 对任意存在订单重复 POST 可稳定打出源站 502（单次约 3.3s 占住处理进程），具备低成本拒绝服务面；定级按「信息泄露 oracle + 可复现故障」取 low/medium。
- 回调端点暴露公网且验签顺序错误，说明支付回调安全模型不完整。

## 5. 常见失败原因
- 全部 400 `fail`：单号不存在，或目标已修（先验签/先判空）；换一个真实单号复测。
- 全部 502：可能是全局故障（与单号无关），必须做步骤 0 的阴性对照；无对照不得判定 oracle。
- 502 页是 Cloudflare 边缘页而非源站：说明源站已崩/被摘除，记录 `cf-ray` 与时间，隔 1–2 分钟复测。
- 返回 200/其他业务体：回调逻辑已改，记录新响应形态。
- 走代理得到 000/HTML：`--noproxy '*'` 直连；该域对代理敏感。

## 6. 修复建议
回调入口先验签、再查单；订单不存在与签名错误统一返回同一最小响应（同长度、同状态码）；对 502 分支加异常捕获与超时，避免单个请求拖垮 worker。