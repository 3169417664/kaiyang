# ai.chatgptzh.com.cn 全路由矩阵：Next.js 边缘 rewrite + Flask/Werkzeug 上游的三态判据

## 一句话

目标同时存在 **Next.js 边缘层（rewrite）** 与 **Flask/Werkzeug 上游**。同一条 `/api/*` 路径只改路径名、不改方法与 body，即可由响应头 `x-matched-path` 与响应体字节数稳定分出三种状态：**未注册 / 边缘已注册但上游无 handler（半部署面） / 真 handler**。据此零凭据摸出 10 条零鉴权真 handler、7 条半部署面、5 条未注册（另 1 条 405）。

## 前置条件

- 目标公网可达，边缘返回 `x-matched-path` / `data-dpl-id` 一类头；上游 404 是短体 Werkzeug 页（本实例 207B），不是 Next 大 404。
- 零账号、零 Cookie、零 Token；全部只读探测。
- 必须 `curl -sk --noproxy '*'` 直连；走代理会改写/截断响应，三态判据直接失效。
- 同一构建才可复用矩阵结论；换构建先重取指纹（`/api/version`、`data-dpl-id`）。

## 三态判据（核心，先做负控）

| 形态 | HTTP | 响应体 | 关键头/特征 | 结论 |
|---|---|---|---|---|
| 未注册路由 | 404 | 84837B（Next 404 兜底页，text/html） | `x-matched-path: /404` | 该路径未进边缘 rewrite 表 |
| 边缘已注册、Flask 无 handler | 404 | 207B（Werkzeug 原生 404，text/html） | `x-matched-path` **回显原路径** | 半部署面：rewrite 已注册，业务实现没上线 |
| 真 handler | 200（或业务码） | JSON，含业务字段 | `Content-Type: application/json` | 零鉴权可达的真实业务处理 |
| 路由存在但方法不对 | 405 | 短体 | `Allow: GET, HEAD, OPTIONS` | 路径已注册，换方法再验 |

```bash
H=https://<target>
# 0) 部署指纹（同构建横向套用）
curl -sk --noproxy '*' -D - -o /dev/null "$H/" | grep -iE 'data-dpl-id|x-matched-path'
# 本实例：data-dpl-id=dpl_HGZNUaxj4Y3DDhf8c6VZGbqLyKjh
curl -sk --noproxy '*' "$H/api/version"
# 本实例：9f8b487

# 1) 负控（必须先做，否则无法区分 404 的两种含义）
curl -sk --noproxy '*' -X POST "$H/api/zzq_nonexistent_9911" \
  -H 'Content-Type: application/json' -d '{}' -D hdr_neg.txt -o body_neg.bin
# 期望：404 / 84837B / x-matched-path: /404

# 2) 候选路径（逐条，不改方法）
curl -sk --noproxy '*' -X POST "$H/api/<candidate>" \
  -H 'Content-Type: application/json' -d '{}' -D hdr.txt -o body.bin
wc -c body.bin; grep -i '^x-matched-path' hdr.txt; grep -i '^content-type' hdr.txt
```

判读顺序：先看 `x-matched-path` 是否 `/404`；否则看 body 是否 207B Werkzeug 404；否则看 `Content-Type` 是否 JSON。

## 本实例矩阵（2026-11-11，约 47 发只读探测）

### A. 10 条零鉴权真 handler（application/json）

| 路径 | 方法 | 观测 |
|---|---|---|
| `/api/order/check-coupon` | POST | 200，券校验业务字段 |
| `/api/order/claim-coupon` | POST | 200 / 151B，`{"phone":"<自控联系方式>"}` 直接返回 5 元续费券码 |
| `/api/order/check-available-cards` | POST | 200，可售卡列表 |
| `/api/recharge-z/check` | POST | 200，充值状态查询 |
| `/api/recharge-z/activate` | POST | 200，激活动作 |
| `/api/session/cancel-subscription` | POST | 200，订阅取消 |
| `/api/session/verify-token` | POST | 200，token 校验回显 |
| `/api/check-account` | POST | 200，账号态查询 |
| `/api/channel/vcard/verify` | POST | 200，兑换凭证校验（同 engagement 的 getgpt.pro 侧存在桩化问题，见 kb#27596，本域按独立实例复核） |
| `/api/visit/session` | POST | 200 / 96B，服务端生成 UUID 会话 |

### B. 7 条半部署面（404 / 207B / `x-matched-path` 回显原路径）

`order/create-v3`、`order/query`、`order/poll-payment`、`order/switch-payment-channel`、`order/pro-upgrade/eligibility`、`order/pro-upgrade/quote`、`invoice/status`

另：`order/coupons` = **405**，`Allow: GET, HEAD, OPTIONS`（路径已注册，方法不对）。

### C. 5 条未注册（404 / 84837B / `x-matched-path: /404`）

`order/prices`、`customer-services/current`、`sc/status`、`rc/meta`（以及随机负控路径）。

## 判据

**成立需同时满足：**

1. 负控随机路径稳定返回 404 + 84837B + `x-matched-path: /404`；
2. 同批候选里同时出现 207B Werkzeug 404（`x-matched-path` 回显原路径）与 JSON 200，两种 404 形态可区分；
3. JSON 200 的响应体确含业务字段（不是 SPA 兜底或固定壳），如 `claim-coupon` 返回真实券码、`visit/session` 返回服务端 UUID；
4. 405 路径的 `Allow` 头与同前缀其它路径行为一致，排除边缘统一 405。

## 影响边界（如实）

- 这是 **信息暴露 / 暴露面测绘** 为主：能精确区分「从未上线」「已挂 rewrite 未实现」「已实现且零鉴权」三类，避免把半部署面误报成可用漏洞。
- 其中 `claim-coupon` 可零凭据领到真实 5 元续费券码，`visit/session` 可在服务端生成 UUID；但未验证批量领券、叠加、核销或资金影响，故整体按 low（info-leak）记录。
- 10 条真 handler 均未做账号/Token 校验是本矩阵的核心结论；是否可进一步写库/权限校验需逐端点单独验证。

## 失败时的常见原因

1. **只打状态码**：两种 404 都返回 404，必须同时看 body 字节数与 `x-matched-path`。
2. **漏了负控**：没有随机路径基线，无法判断 84837B 是站点兜底还是路由不存在。
3. **走了代理**：`x-matched-path` 被剥离或 body 被改写，三态全部糊掉。
4. **拿错域名/构建**：`data-dpl-id` 或 `/api/version` 不同即为另一部署，矩阵不可直接套用。
5. **用 GET 打 POST 路由**：会得到 405，被误判成不存在；先按前端契约确定方法。
6. **尾部斜杠/大小写**：边缘 rewrite 常按精确前缀匹配，`/api/order/query/` 与 `/api/order/query` 可能落在不同分支。

## 复用建议

换目标时只改 `H`；保留「负控 → 207B 半部署 → JSON 真 handler → 405 方法位」四步。该打法适用于一切 **边缘 rewrite + 传统框架上游** 的混合部署（Next.js、Cloudflare Workers、Nginx ingress + Flask/Express）。