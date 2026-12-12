# /api/gpt-&lt;子系统&gt;/query/batch 与 /service-status：两个未登记 handler 零鉴权可达业务层

## 一句话结论

自研 Next.js 代充/兑换站上，两个此前未登记的 handler 在零 Cookie / 零 Authorization 下、仅凭可任意伪造的同源 `Origin`/`Referer` 就返回**业务层 HTTP 400 JSON**（而非 Next.js 的 404 HTML 兜底）：

- `POST /api/gpt-&lt;子系统&gt;/query/batch` → 400 / 39B `{"error":"请输入要查询的兑换凭证"}`
- `GET  /api/gpt-&lt;子系统&gt;/service-status?product=chatgpt` → 400 / 39B `{"error":"服务产品参数不正确"}`

说明 handler 真实存在且零鉴权可达业务层；但本轮 5 种参数投法均未命中 query/batch 的真实参数名，service-status 的 product 取值也未命中，无任何数据回显 → 仅按「接口面存在性」定 medium。

## 路径获取（不要照抄脱敏串）

材料中记录的路径为 `/api/gpt-soucommand execution validation/...`，其中的空格/连字符是材料侧脱敏替换痕迹。**实际路径必须以目标当前前端 chunk 为准**：

```bash
H='https://<host>'
curl -sS --noproxy '*' "$H/chong" -o chong.html
grep -oE '/_next/static/chunks/[^"]+\.js' chong.html | sort -u > chunks.txt
while read -r c; do
  curl -sS --noproxy '*' "$H$c" | grep -nE 'query/batch|service-status|/api/gpt-' && echo "[$c]"
done < chunks.txt
```

同族接口族常见形态还有 `/api/gpt-<name>/verify`、`/api/gpt-<name>/query`，可一并 grep。

## 前置条件

1. 目标公网可达；零账号 / 零 Cookie / 零 Authorization / 零验证码。
2. 必须带与目标精确同源的 `Origin: https://<host>` + `Referer: https://<host>/chong`。缺则 403/57B `{"error":"请求来源异常，请刷新页面后重试"}`；这是只比对请求头的软同源校验，可任意伪造。
3. `curl --noproxy '*'` 直连。走记录/企业代理会改写响应或 TLS 中断，出现 000 / 非预期 HTML，是本类目标最常见假阴性来源。

## 判据一：业务 JSON 400 ≠ Next.js 404 HTML

Next.js 对不存在的 `/api/*` 路由返回统一 HTML 兜底（本例 16601B，含 `<!DOCTYPE html>` 与 `data-dpl-id="dpl_..."`）。真实 handler 会返回业务 JSON。二分法如下：

```bash
H='https://<host>'; J='Content-Type: application/json'

# 0) 阴性对照：伪造同级不存在的路径
curl -sS --noproxy '*' -o /tmp/neg.body -w '%{http_code} %{size_download}\n' \
  -X POST "$H/api/gpt-<子系统>/verify/batch" -H "$J" \
  -H "Origin: $H" -H "Referer: $H/chong" \
  --data '{"codes":["AAAA-BBBBB"]}'
# 期望 404 + 16601B HTML → 证明该族没有通配 JSON 兜底

# 1) 批量面：真实 handler
curl -sS --noproxy '*' -i -X POST "$H/api/gpt-<子系统>/query/batch" -H "$J" \
  -H "Origin: $H" -H "Referer: $H/chong" \
  --data '{"cdks":["AAAA-BBBBB","CCCC-DDDDD"]}'
# 期望 HTTP 400 / 39B / {"error":"请输入要查询的兑换凭证"} → 已进入业务层

# 2) 服务状态面
curl -sS --noproxy '*' -i "$H/api/gpt-<子系统>/service-status?product=chatgpt" \
  -H "Origin: $H" -H "Referer: $H/chong"
# 期望 HTTP 400 / 39B / {"error":"服务产品参数不正确"}
```

判据：若同级伪造路径也返回业务 JSON，则说明是通配兜底，本结论不成立；只有当「真实路径业务 JSON 400 + 伪造同级路径 404 HTML」同时成立，才能判定 handler 真实存在。

## 判据二：参数名探测（本轮已试，均未命中）

query/batch 的 5 种投法全部返回同一 400/39B（数组、换行分隔串、单字段等）。⇒ handler 与批量能力真实存在，但参数名不在上述范围内。下一步应从 chunk 精读调用点：搜索 `query/batch` 附近的 `body:JSON.stringify(...)`、`cdk`、`codes` 等关键字，还原真实字段名与分隔方式。

service-status 的 `product=chatgpt` 与无参请求均返回同一 400/39B。前端调用点为 `service-status?product=encodeURIComponent(e)`，`e` 取自 `service_product` 字段，取值疑为 `chatgpt_plus` / `claude_pro` 等下划线标识；可从商品/服务列表或 `service_product` 字符串常量枚举候选值。

## 失败时的常见原因

| 现象 | 原因 |
|---|---|
| 403/57B「请求来源异常」 | 漏 Origin 或 Referer；两者都带且 host 与目标一致 |
| 404 + 16601B HTML | 路径不对（材料脱敏串不能直接照抄）或构建已改路由；按当前 chunk 现取 |
| 400/39B 但换任何参数都不变 | 参数名未命中，按「参数名探测」继续 |
| 000 / TLS EOF / 响应被截断 | 走了代理，改 `--noproxy '*'` |
| 405 | 方法错：query/batch 只 POST，service-status 只 GET |
| 200 但返回 SPA HTML | 打到前端静态域而非 API 路由，换正确的 API host |

## 边界（不超卖）

- 已证实：两个 handler 真实存在、零鉴权可进入业务层、同级伪造路径走 404 HTML 兜底。
- 未证实：query/batch 的真实参数名与成功响应；service-status 的合法 product 取值与返回内容；任何数据回显。
- 结论定位：**暴露面/接口存在性**，不是数据泄露。一旦定参，query/batch 将成为第二个批量 oracle，service-status 可能与 `/api/card-recharge/stock` 镜像，成为实时库存/在售状态读取面，届时需重新定级。