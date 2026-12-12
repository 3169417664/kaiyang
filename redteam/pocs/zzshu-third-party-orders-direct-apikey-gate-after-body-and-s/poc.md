# card.zzshu.pro /api/v1/third-party/orders/direct —— X-API-Key 鉴权顺序缺陷（Key 非空门第 7 步 + Key 有效性滞后于卡字段 Schema/卡库分配）

## 适用场景
FastAPI / pydantic 风格后端的「第三方开放接口」，用 `X-API-Key` 做接入鉴权。典型症状：
- 无 Key 打业务端点不会立刻 401，而是先回 422（body 字段缺失）或业务错误码；
- 兄弟端点却都是入口 401。
说明鉴权检查被写在 handler 内部（某一步）而不是路由依赖 / 中间件，属于**鉴权顺序缺陷**（gate 存在但太晚），不是「漏挂鉴权」。
本条目为同一端点的两轮独立验证合并：第一轮定位「Key 非空门在第 7 步」，第二轮用 16 变体边界矩阵证明「Key 有效性校验还排在 cardNumber Schema 与卡库分配之后」。

## 前置
- 目标域名可达，零账号 / 零 Cookie / 零 API Key；
- **必须 `curl --noproxy '*'` 直连**：本环境走代理会改写/缓存响应，是本类结论第一假阴性来源；
- 只读探测，不建单、不触发任何写操作；
- 预算：≤50 次/入口、≤5 分钟；本轮 16 次请求严格串行、相邻 ≥7s。

## 第 1 步 阴性基线：兄弟端点应在入口被拦
```bash
H='https://card.zzshu.pro'
for p in user/status history recharge; do
  curl -sk --noproxy '*' -o /tmp/o.txt -w "$p [%{http_code} %{size_download}B]\n" \
    "$H/api/v1/third-party/$p"
  head -c 200 /tmp/o.txt; echo
done
```
判据：全部 `401` + `{"code":40106,...}`（或同族入口错误码）⇒ 该产品整体有入口级 Key 闸。

## 第 2 步 主判据 A：无 Key + 空对象 → FastAPI 原生 422
```bash
curl -sk --noproxy '*' -X POST "$H/api/v1/third-party/orders/direct" \
  -H 'Content-Type: application/json' -d '{}' \
  -w '\n[%{http_code} %{size_download}B]\n'
```
命中形态：`HTTP 422` + `application/json`，body 为 FastAPI detail 数组：
`[{"type":"missing","loc":["body","orderType"],"msg":"Field required","input":{}}]`
⇒ body schema 校验先于 X-API-Key 执行。

## 第 3 步 主判据 B：无 Key + 合法 orderType → 400/40005
```bash
curl -sk --noproxy '*' -X POST "$H/api/v1/third-party/orders/direct" \
  -H 'Content-Type: application/json' -d '{"orderType":"direct"}' \
  -w '\n[%{http_code} %{size_download}B]\n'
```
命中形态：`HTTP 400` + `{"code":40005,"message":"token 必须是完整 Session JSON 对象"}`
⇒ session/token 解析（handler 第 3~6 步）也先于 X-API-Key（第 7 步）执行。

## 第 4 步 token 前置校验五分支 oracle（全程无 Key）
完整占位 Session JSON（含 user/expires/account.planType/accessToken/sessionToken；accessToken 自签 HS256、签名段为固定非法值）逐项删除/改值，得到 5 个可区分分支：

| 变体 | HTTP/长度 | code | message |
|---|---|---|---|
| 无 token / 非对象 | 400 / 80B | 40005 | token 必须是完整 Session JSON 对象 |
| 删 sessionToken | 400 / 98B | 40028 | token 中缺少 sessionToken，请提交完整 Session JSON |
| accessToken exp=now-86400 | 400 / 60B | 40027 | accessToken 已过期 |
| 删 account.planType | 400 / 78B | 40030 | Session JSON 中缺少 account.planType |
| token 六项全齐、无 Key | 401 / 67B | 40106 | 请求头中缺少 X-API-Key |

判据：前四类均先于 Key 门；第五类才是 Key「非空」门。`orderType=direct/card_key/cdk`、`planType=plus/codex/非法值`、空 `X-API-Key;` 头共 7 组，全部回落到同一 67B / 40106，sha256=`bef120921dad50fde31de7c79b1f8c83df2cbe686150dfbb857f294d9d195722` ⇒ Key 非空门位置不随 orderType / planType 变化。

## 第 5 步 反证「闸存在」：错误 Key 必须 401/40107
```bash
curl -sk --noproxy '*' -X POST "$H/api/v1/third-party/orders/direct" \
  -H 'Content-Type: application/json' \
  -H 'X-API-Key: invalid-0000000000' \
  -d '{"orderType":"direct"}' -w '\n[%{http_code}]\n'
```
命中：`401` + `{"code":40107,...}`
⇒ 这是**顺序缺陷**，不是「没做鉴权」。若错误 Key 也 200，改判为「Key 只记录不校验」，结论完全不同。

## 第 6 步 核心扩展：Key 有效性校验滞后于 cardNumber Schema 与卡库分配
前置：完整占位 token（六项齐）+ **非空但未登记**的 Key（如 `ZZPROBE207INVALIDKEY`）。

### 6.1 direct 分支：先 cardNumber Schema，后 Key 有效性
```bash
# 缺 cardNumber
curl -sk --noproxy '*' -X POST "$H/api/v1/third-party/orders/direct" \
  -H 'Content-Type: application/json' -H 'X-API-Key: ZZPROBE207INVALIDKEY' \
  -d '{"orderType":"direct","planType":"plus","token":{...完整占位...}}'
# → 400 / 62B / 40020「cardNumber 格式无效」

# 补 Luhn 合法测试卡号后
curl -sk --noproxy '*' -X POST "$H/api/v1/third-party/orders/direct" \
  -H 'Content-Type: application/json' -H 'X-API-Key: ZZPROBE207INVALIDKEY' \
  -d '{"orderType":"direct","planType":"plus","token":{...完整占位...},"cardNumber":"4242424242424242","expMonth":12,"expYear":2032,"cvv":"123"}'
# → 401 / 63B / 40107「兑换凭证无效或不存在」
```
判据：40020 早于 40107 ⇒ Key 有效性校验排在 cardNumber 字段 Schema 之后。

### 6.2 card_key 分支：先卡库分配，后 Key 有效性
```bash
curl -sk --noproxy '*' -X POST "$H/api/v1/third-party/orders/direct" \
  -H 'Content-Type: application/json' -H 'X-API-Key: ZZPROBE207INVALIDKEY' \
  -d '{"orderType":"card_key","planType":"plus","token":{...完整占位...},"cardKey":"ZZPROBE-207-NOTEXIST"}'
# → 400 / 60B / 40012「暂无可用卡信息」
```
判据：40012 同样早于 40107 ⇒ 卡库分配步骤先于 Key 有效性校验；同时暴露「平台卡库当前无可用卡」这一业务状态。

### 6.3 orderType 枚举门
`orderType=cdk` + 无效 Key → 400 / 78B / 40020「orderType 必须是 direct 或 card_key」。注意 40020 在本接口既用于 cardNumber 格式，也用于 orderType 枚举校验，判读时结合 message 文案。

## 第 7 步 零建单证否（16 变体边界矩阵）
- 7/7 无 Key 变体 → 401/67B/40106（同 sha）；
- 16/16 全为 400/401 错误体，`data` 一律 `null`，无 `order_no` / `card_key` / `trade_no` / 任何订单对象；
- 文档流水线第 12 步「建单」从未触达；
- 收费模式下未登记 Key 明确回 40107 而非 99990 占位 ⇒ **零凭据建单不成立**。

## 判定表（缺一不可）
| 观测 | 结论 |
|---|---|
| 兄弟端点无 Key → 401/40106 | 产品有入口级 Key 闸 |
| 本端点无 Key + `{}` → 422 + FastAPI detail | body 校验先于 Key |
| 本端点无 Key + `{"orderType":"direct"}` → 400/40005 | 会话校验先于 Key |
| token 五分支 40005/40028/40027/40030/40106 | Key 非空门位于 token 六项之后 |
| 错误 Key → 401/40107 | Key 校验存在，缺陷是顺序 |
| 非空未登记 Key + 缺 cardNumber → 40020；补齐后 → 40107 | Key 有效性滞后于卡字段 Schema |
| card_key + 非空未登记 Key → 40012 | 卡库分配早于 Key 有效性 |

## 失败 / 误判排查
1. **422 必须确认是 FastAPI 原生 detail**（JSON、数组、含 `loc`/`msg`/`type`）。若 422 是 Cloudflare 或 nginx 的 HTML 页，本条不成立。
2. **写错请求头不算**：`X-API-Key` 大小写不敏感，但部分网关用 `x-api-key`，两种都试一次。
3. **兄弟端点也 422** ⇒ 整站都没有入口鉴权，应改判为「整站非预期」，不要硬套本条。
4. **错误 Key 回 200** ⇒ 是 Key 未校验，不是顺序问题。
5. **非空 Key 直接回 40107**（未先回 40020/40012）⇒ 该部署的 Key 有效性校验已前移，扩展结论不成立，只能保留第一轮的「非空门靠后」结论。
6. 走代理时 422/400 可能被代理层改写为 502/000，必须 `--noproxy '*'`，并 `-v` 确认请求真的到达目标。
7. 「零建单」判据必须看响应体有无 `order_no`/`card_key`/`trade_no` 或 `data` 非 null，不能只看 HTTP 码。

## 残余条件性风险（未证）
卡库有货时，card_key 分支在未登记 Key 下已推进到「分配卡」步骤（40012 早于 40107），理论上存在「先分配/建单、后校验 Key」窗口；本环境卡库为空，无法实测，不据此主张可建单。

## 证伪条件
1. 若任一 token 齐备的 orderType 变体在无 Key 下返回非 40106 → 「Key 非空门位置一致」不成立（实测 7/7 全 40106 同 sha）。
2. 若无效 Key + 缺 cardNumber 直接回 40107 → 「Key 有效性滞后于 Schema」不成立（实测回 40020）。
3. 若 16 次中出现任一 200 或 data 非 null → 零凭据建单成立（实测零次）。

## 影响与边界
- 单独不可变现（low）；构成非预期 Session-JSON 字段校验 oracle（5 分支可判断 token 缺哪一项/是否过期）+ 路由级鉴权一致性缺陷。
- 未创建订单、未消耗卡台额度、未读取订单/用户数据、未做二次利用。
- 4 个 `/api/v1/third-party/tools/*` 端点不在本次验证范围，换目标时可补测。

## 复现产物
验证脚本与原始响应落盘目录：`/root/artex/data/tasks/207/`。