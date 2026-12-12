# Bitrefill /promo-subscription 促销订阅端点：零入参校验 + 恒定假成功（不发券）

## 一句话结论
`POST /api/accounts/promo-subscription`（api 域镜像 `POST /v1/rebeca/promo-subscription`）是一个 **lead-capture 残留接口**：服务端不读 email、不读 promo_type、不看会话，四种完全不同的输入返回**逐字节相同**的 `200 / 67B` 静态文案与同一 `etag`。它**不铸造任何券码**，对「优惠券叠加 / 重复使用 / 零元获卡」这条轴是**证否**结果，不要在这条路上继续投入。

## 前置条件
1. 美国出口（非美出口在业务面会 `400 country_block`，先自检）：`curl -sS --noproxy '*' https://www.bitrefill.com/cdn-cgi/trace | grep -E '^(ip|loc|colo)='` → 必须 `loc=US`。
2. curl 8.x + 浏览器 UA；写请求间隔 ≥12s（www 侧约 3 发即转 Cloudflare 429）。
3. **无需任何账号/Cookie/Authorization**；持自有会话结果亦相同（见四态 D）。

## 复现（可直接照抄）

```bash
B=https://www.bitrefill.com
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
J='Content-Type: application/json'

# 0) 挂载判定：GET 应为 404，证明不是统一拦截层伪造的 200
curl -sS --noproxy '*' -A "$UA" -o get.bin -w 'GET  %{http_code} %{size_download}\n' \
     "$B/api/accounts/promo-subscription"
cat get.bin      # <pre>Cannot GET /v1/rebeca/promo-subscription</pre>  167B

# 1) OPTIONS：证明路由真实挂载且只在 POST 上
curl -sS --noproxy '*' -A "$UA" -X OPTIONS -D - -o /dev/null \
     "$B/api/accounts/promo-subscription" | grep -iE '^HTTP|^allow'
# HTTP/2 200 / allow: POST

# 2) 四态对照（每发间隔 ≥12s；比较 body 的 sha256 与响应头 etag）
post(){ curl -sS --noproxy '*' -A "$UA" -X POST "$B/api/accounts/promo-subscription" \
        -H "$J" -H "Origin: $B" -D "h_$1.txt" -o "b_$1.bin" -w "$1 %{http_code} %{size_download}\n" \
        --data "$2"; echo "  etag: $(grep -i '^etag' h_$1.txt | tr -d '\r')"; }
post A '{}'                                                                          # 空 body
post B '{"email":"a@example.com","first_name":"A","last_name":"B","promo_type":"nft.com_promo2022"}'
post C '{"email":"c@example.com","first_name":"C","last_name":"D","promo_type":"auscryptocon_promo2022"}'
post D '{"email":"c@example.com","first_name":"C","last_name":"D","promo_type":"auscryptocon_promo2022"}'  # 另加自有会话 Cookie
sha256sum b_A.bin b_B.bin b_C.bin b_D.bin      # 四个 sha256 完全相同
# body 恒为：{"status":"success","message":"You've been signed up successfully"}

# 3) api 域镜像
curl -sS --noproxy '*' -A "$UA" -X POST 'https://api.bitrefill.com/v1/rebeca/promo-subscription' \
     -H "$J" -H "Origin: $B" --data '{}' -w '\n%{http_code} %{size_download}\n'
# 200 / 67B，同文案同 etag

# 4) 反证：前端硬编码的 promo_type 常量不是券码
for C in nft.com_promo2022 auscryptocon_promo2022; do
  curl -sS --noproxy '*' -A "$UA" -X POST "$B/api/accounts/coupon/soft_validate" \
       -H "$J" --data "{\"couponCode\":\"$C\"}" -w "  <= $C %{http_code}\n"
done
# 均 400 / {"status":"coupon_invalid","message":"Promo code \"...\" is invalid"}
```

## 判据（必须同时成立）
1. **挂载是真的**：`GET` 同路径 404/167B `<pre>Cannot GET /v1/rebeca/promo-subscription</pre>`，而 `OPTIONS` 200 + `allow: POST` ⇒ 非未挂载假阴性，也非统一拦截层伪造。
2. **入参确实不被读取**：A/B/C/D 四态 body 的 **sha256 完全相同**（本环境实测 `0b27f347171b61a39adebeb37e759358d3e7e62457d605a4ed0ea67ced0d7d44`）、**etag 完全相同**（`W/"43-ZQX2TaoqzcRMtm8+ZTKqxarFcBY"`）。任一差异即说明入参被读，结论不成立。
3. **响应不含任何发券字段**：JSON 键只有 `status` + `message`；出现 `couponCode/promoCode/code/voucher` 任一即存在发券可能。
4. **常量不是券码**：前端 chunk 里的 `nft.com_promo2022` / `auscryptocon_promo2022` 送 `POST /api/accounts/coupon/soft_validate` 均 `400 coupon_invalid`。
5. **无副作用**：提交前后 `GET /api/accounts/account` 逐字段 diff，仅 `web3_addresses`（历史遗留）与 `depositFxRates`（汇率抖动）变化，正则扫 `coupon|promo|voucher|discount` 零命中；自建一次性邮箱观察窗内 Bitrefill 域零投递。

## 常见失败原因 / 假阴性来源
- **非美国出口**：业务面直接 `400 country_block`，会误判为「端点不存在」。先跑 `/cdn-cgi/trace` 确认 `loc=US`。
- **触发 Cloudflare 429**：www 侧约 3 发即转 `Just a moment...`，需要 ≥10~15s 间隔或换 sid；429 页不是端点响应。
- **只看 `status:"success"` 就认定「登记成功/发券成功」**：本端点对空 body 也 success，`success` 字段零信息量，必须用四态字节对照。
- **把 api 域 `/v1/rebeca/accounts/promo-subscription` 当同一路由**：该路径 404/177B `Cannot POST`（api 域无 `accounts` 段）；`/v2/accounts/promo-subscription` 是 401/63B `no_token`（v2 另一套鉴权前置），三条别混。
- **以为 promo_type 能注入**：未测「传对象/算子（`{"$ne":null}`）能否在 DB 层产生差异」，但即使有差异也仅是校验缺陷面，与本条「不发券」结论不冲突。
- **拿自建邮箱收件箱当唯一判据**：投递窗口可能 >10 分钟或走第三方 newsletter 名单，本条以服务端字节等价为主判据，投递仅作交叉证据。

## 影响边界（诚实界定）
- 未证明该端点写入任何存储（空 body 也 success 反而暗示大概率不落库），因此**不主张**「任意邮箱被登记 / 被骚扰」的实际危害。
- 未造成任何券码、余额、发票或账号状态变化；定级 low 仅基于「零入参校验 + 恒定假成功」这一可复现实现缺陷。
- 对本类目标的实战价值是**负面情报**：见到 `promo-subscription` / newsletter 订阅型端点不要当优惠券入口，直接把券轴排除。

## 关联
- 同站券轴其他负面结论：`bitrefill-sponsored-payment-eip3009-502-burns-authorization`（EIP-3009 代付全链路证否）。
- 同站写面零鉴权对照：`bitrefill-cart-coupon-delete-unauth-write`（cart 侧才是真写点）。