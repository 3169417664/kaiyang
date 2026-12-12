# 代充站 POST /api/sc/redeem 零鉴权接口契约还原（三段错误判据）

## 1. 前置

- 目标 443 可达；**零** Cookie / Token / Authorization / Referer。
- 必须在 URL 或 Host 头里指定真实业务 vhost（源站 IP + `Host: <domain>` 亦可）；直接打裸 IP 默认站点会落静态页或 404。
- `curl -sS -k --noproxy '*'` 直连；串行 ≥3s。
- 只做契约探测：**不要**为了"证明能兑换"去构造真实卡密或他人账户会话。

## 2. 请求

```bash
H='https://<代充站域名>'          # 或 https://<源站IP> + -H 'Host: <域名>'
J='Content-Type: application/json'
C=(--noproxy '*' -k -sS -m 20 -A 'Mozilla/5.0 Chrome/131.0.0.0')

# A) 空 body
curl "${C[@]}" -X POST "$H/api/sc/redeem" -H "$J" -d '{}' -w '\n[%{http_code} %{size_download}B]\n'

# B) 带卡号/充值单/覆盖标记/令牌
curl "${C[@]}" -X POST "$H/api/sc/redeem" -H "$J" -d '{
  "card_key":"<任意卡号>","recharge_id":"<任意单号>",
  "confirm_override":false,"token":"<任意串>"
}' -w '\n[%{http_code} %{size_download}B]\n'

# C) 再补目标账户会话
curl "${C[@]}" -X POST "$H/api/sc/redeem" -H "$J" -d '{
  "card_key":"<任意卡号>","recharge_id":"<任意单号>",
  "confirm_override":false,"token":"<任意串>",
  "account_info":{...},"session_info":{...}
}' -w '\n[%{http_code} %{size_download}B]\n'
```

## 3. 判据（三档必须全部命中）

| 档位 | 请求 | 实测响应 | 含义 |
|---|---|---|---|
| A | `{}` | 400 / **81B**「请输入兑换凭证」 | 已进入 handler（不是统一 401/404），但缺凭证字段 |
| B | card_key + recharge_id + confirm_override + token | 400 / **116B**「请提供完整账户信息。」 | 凭证字段结构对了，继续要求目标账户信息 |
| C | 在 B 上补 account_info / session_info | 400 / **75B**「兑换凭证无效」 | 进入凭证校验分支，卡号被判无效 |

补充确定性对照（证明不是随机/分桶）：

- 换**两张不同**的卡号，C 档响应**逐字节相同**；
- `confirm_override` 传 `true` / `false`，响应**逐字节相同** —— 该字段不影响判定；
- 全程 6 发，**零 200**。

成立结论：业务契约 = **有效兑换凭证 × 完整的目标账户会话/accessToken**，两者必须同时为真；单靠匿名请求无法推进到兑换成功。该接口本身是"零鉴权可达的业务面 + 状态 oracle"，不是可直接兑换的漏洞。

## 4. 常见失败原因

| 现象 | 原因 / 处置 |
|---|---|
| 404 / 静态页 / 404 HTML | 没带正确 Host，打到默认站点或前置层 |
| 401 / 403 统一文案 | 该实例已加鉴权中间件，本条不适用 |
| 只有一档 400，后续档位不变 | 字段名与版本不符：`token` 可能叫 `access_token`/`redeem_token`，`account_info` 可能要求 `account`/`session`；从同站前端 bundle 现取字段名 |
| C 档返回 400/116B 而不是 75B | `account_info`/`session_info` 结构不完整（服务端先判结构再判卡） |
| 响应被压缩/改写、长度漂移 | 走了代理；改 `--noproxy '*'` 复测 |
| 拿到 200 | 说明凭证真实有效 —— 立即停手，不要继续兑换 |

## 5. 关联面

- `GET/POST /api/sc/status`：同站订单/兑换状态存在性 oracle，可与本条组合判断"单号是否存在"，但同样不提供可兑换能力。
- 同类"零鉴权兑换接口"条目（其他厂商的 CDK batch/lookup）只共享方法学，不共享字段契约。

## 6. 边界

- 未取得任何有效卡密，未完成兑换，未触碰他人账户。
- 定级 medium：泄露业务契约与状态判定面；不主张资金/凭证获取。