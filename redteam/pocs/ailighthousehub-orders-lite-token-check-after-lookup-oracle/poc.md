# ailighthousehub GET /api/orders/{orderNo}?lite=1：令牌校验发生在查库之后 → 订单存在性 oracle

## 0. 一句话

`GET /api/orders/{orderNo}?lite=1` 的鉴权顺序是「先按 orderNo 查库 → 再要求 X-Order-Lookup-Token」：

- 真实订单 → **401 / 145B** `ORDER_TOKEN_REQUIRED`
- 不存在订单 → **404 / 89B** `ORDER_NOT_FOUND`

两态文案、体积、错误码三重可分，构成零凭据的订单存在性 oracle。查询所需的 `X-Site-Assertion` 可以匿名从 `/api/content/site?host=<品牌站域>` 换取（约 174 字符，TTL ~600s，不绑会话/IP）。令牌本身未被攻破（本入口无法读取订单正文）。

关键补强：**带任意伪 token 与完全不带 token，对同一真实单的响应字节级完全一致（md5 同值）**，说明该 401 只由「单号是否命中」驱动，与 token 内容无关。

## 1. 前置条件

- 零账号 / 零 Cookie / 零 Authorization。
- 一枚 `X-Site-Assertion`：`GET /api/content/site?host=<品牌站域名>`（匿名下发）。
- 桌面浏览器 UA；串行、间隔 3.2–3.5s（该域有间歇性 CF/边缘质控）。
- `?lite=1` 必带：不带时可能走另一条分支（会先要求登录态，掩盖 oracle）。

## 2. 取站点断言（注意字段名）

**现网字段名是 `data.siteAssertion`**（2026-11-12 复核）。旧写法取 `data["assertion"]` 会拿到空串，后续所有请求都会掉进「无断言」分支，表现为真单也回 404/89B 而被误判为 oracle 失效。

```bash
API=https://api.<平台域>
HOST_HDR='<品牌站域名>'        # 例如某代充品牌前端域
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

AS=$(curl -sS -k --noproxy '*' "$API/api/content/site?host=$HOST_HDR" \
      -H "User-Agent: $UA" \
      | python3 -c 'import sys,json;d=json.load(sys.stdin)["data"];print(d.get("siteAssertion") or d.get("assertion") or "")')

# 自检：必须非空且长度约 174
echo "len=${#AS}"
```

断言形态约 174 字符，约 10 分钟有效，Host 声明型（不绑会话/客户端/IP）。
payload 解包：`{"v":1,"host":"<brand>","siteType":"platform","exp":<unix>,"nonce":"<16字符>"}`。

## 3. 主判据（三态 + 字节级指纹）

```bash
REAL='<真实单号>'; FAKE='<邻近伪单号，仅改尾几位>'

# A) 真实订单，不带 token
curl -sS -k --noproxy '*' -o a.json -w 'A %{http_code} %{size_download}B\n' \
  "$API/api/orders/$REAL?lite=1" \
  -H "X-Site-Host: $HOST_HDR" -H "X-Site-Assertion: $AS" -H "User-Agent: $UA"
# 401 145B {"success":false,"error":{"code":"ORDER_TOKEN_REQUIRED","message":"请输入查询密码，或使用包含查询令牌的链接查看订单。"}}

# B) 同一真实订单，带 12 位伪 token（应与 A 字节级相同）
curl -sS -k --noproxy '*' -o b.json -w 'B %{http_code} %{size_download}B\n' \
  "$API/api/orders/$REAL?lite=1" \
  -H "X-Site-Host: $HOST_HDR" -H "X-Site-Assertion: $AS" -H "User-Agent: $UA" \
  -H "X-Order-Lookup-Token: aaaaaaaaaaaa"

# C) 邻近伪单（同长度同前缀，仅尾段不同）
curl -sS -k --noproxy '*' -o c.json -w 'C %{http_code} %{size_download}B\n' \
  "$API/api/orders/$FAKE?lite=1" \
  -H "X-Site-Host: $HOST_HDR" -H "X-Site-Assertion: $AS" -H "User-Agent: $UA" \
  -H "X-Order-Lookup-Token: aaaaaaaaaaaa"

md5sum a.json b.json c.json
# 期望（2026-11-12 实测指纹）：
#   a.json = b.json = 495362e03685f5eee96bb0a75550498e  (401 / 145B)
#   c.json            = eaa49e3554b1ea27829a70581d32baa5  (404 / 89B)
```

`a` 与 `b` 的 md5 相同是本条最关键的排他性证据：**错 token 不会产生任何差异化响应**，因此 A 的 401 只能解释为「查库命中后撞到令牌门」，而不是「token 内容不合规」。

若持有自控 token（建单时 201 返回的 lookupToken），可再加阳性对照，证明该单确实存在：

```bash
curl -sS -k --noproxy '*' -o d.json -w 'D %{http_code} %{size_download}B\n' \
  "$API/api/orders/$REAL?lite=1" \
  -H "X-Site-Host: $HOST_HDR" -H "X-Site-Assertion: $AS" -H "User-Agent: $UA" \
  -H "X-Order-Lookup-Token: <自控 lookupToken>"
# 200 约 1662B，data.order 内含 orderNo / 脱敏 email / sku / status
```

## 4. 判据速查

| 观测 | 结论 |
|---|---|
| 真实单 → 401 ORDER_TOKEN_REQUIRED / 145B | 查库命中，才走到令牌门 |
| 伪单 → 404 ORDER_NOT_FOUND / 89B | 查库未命中，用于反证 |
| **真实单 + 任意伪 token → 与不带 token 的响应 md5 完全相同** | 排除 token 语义分叉，401 只由存在性驱动（本条核心判据） |
| 完全不带 X-Site-Assertion → 真单也回落 404/89B，与假单**同字节** | 站点声明是钥匙，不能省（阴性对照必做） |
| assertion 末位改一个字符 → 两单均 401/123B `SITE_ASSERTION_EXPIRED` | 签名位校验在，且不泄露存在性（第二阴性对照） |
| 断言取值取到空串（字段名用错）→ 真单也 404/89B | 先 `echo ${#AS}` 自检，`siteAssertion` 而不是 `assertion` |
| 缺 `X-Site-Host` 或填无关域 → 结果不变 | 作用域由 assertion 内 host 决定，不由该头决定 |
| 带 `lite=0` 或不带 lite → 先要登录态 | 会掩盖 oracle，务必用 `?lite=1` |
| 两态体积差稳定（145 vs 89） | 比文案更稳的判据，适合批量 |

## 5. 跨站点 / 跨用户验证（最强证据，零 token）

用某品牌 siteType=platform 的 assertion，在**完全不持有任何 lookupToken** 的前提下探测 7 个由其他 worker 真实创建（建单时 201 可见）的订单：

```
<a 单1> → 401 ORDER_TOKEN_REQUIRED
<a 单2> → 401 ORDER_TOKEN_REQUIRED
<a 单3> → 401 ORDER_TOKEN_REQUIRED
<a 单4> → 401 ORDER_TOKEN_REQUIRED
<a 单5> → 401 ORDER_TOKEN_REQUIRED
<a 单6> → 401 ORDER_TOKEN_REQUIRED
<a 单7> → 401 ORDER_TOKEN_REQUIRED
<姊妹假号，实际不存在> → 404 ORDER_NOT_FOUND
```
⇒ **7 真 / 1 假，零误报**。一个 token 都没有，纯靠匿名 assertion + 二分即可逐单判真伪。

**站点隔离是真实防线（双向对照）**：A 站 assertion 读 B 站订单 → 全部 404；B 站 assertion 读 A 站订单 → 404。
⇒ oracle 边界 = **单站点内任意订单**，不能跨品牌。

## 6. 稳定性与限流实测

- 单域内：2 张真实单 + 20 个邻近号 + 4 个跨日构造号 = 28 次抽样，真单恒 401、其余全 404。
- 交替 real/fake 连打 3 轮（R1/R2/R3 均 real=401 fake=404）；带与不带 `?lite=1` 均同二分 ⇒ 非缓存、非偶发。
- 25 次纯 404 burst（无 sleep）→ 零 429（**伪造号探测基本无限流**）。
- 6 次真实单 401 连打 → 全 401。
- 但「同一秒 20 个不同后缀」的混合批次中第 14 次起出现 429，等 15s 恢复
  ⇒ 真实单确认分支有约 **10–13 次/短窗口**的软限。足以小批量判真伪，但按秒全空间枚举不成立。

## 7. 影响边界

只泄露「某个 orderNo 是否存在」这一比特，不泄露 email/金额/状态/redeemCode/lookupToken 任何字段
（真读仍需 token 与 orderNo 配对；A 单的 token 读 B 单、B 的 token 读 A 单均 401，**IDOR 不成立**）。

orderNo = `YLJ + YYMMDD + HHMMSS + 4 位随机`，前缀由创建时间决定、仅 4 位尾巴（10000 空间/秒）。
配合本 oracle 与「伪造号不限流」，可对**指定秒段**做小范围真伪扫描并估算单量；
但真实单确认分支有软限，按秒全空间枚举不成立。

定级 **medium**：单条仅 1 bit 且不含任何 PII/B 端字段；若后续与任何「能拿到某单 token」的通道组合，
则直接升级为订单库读取。

## 8. 失败时的常见原因

1. **断言字段名用错**：现网是 `data.siteAssertion`，取 `data.assertion` 得空串 → 真单也回 404/89B。先打印长度自检。
2. **没带 `?lite=1`**：走的是需要登录态的完整投影，一律 401，看不到两态差分。
3. **断言过期**：约 600s，重取即可；批量任务应在中途刷新一次。
4. **`X-Site-Host` 与断言里的 host 不一致**：语义由 assertion 决定，排障时以 assertion 为准。
5. **用不存在的品牌 host 取断言**：`/api/content/site` 直接失败，无法进入 oracle。
6. **频率过密**：真实单分支 3.2–3.5s 间隔；出现 429 等 15s，别判「入口消失」。
7. **真单返回 404**：单号抄错（本族订单号含大小写与数字，注意 `0O`/`1l` 混淆），或该单属于另一站点租户。

## 9. 关联

- 同平台「单凭 redeemCode 反查整单」（零鉴权读整单，含脱敏邮箱/金额/支付通道）见 kb#27802 —— 那是**真读**，本条是**只判存在**，不可相互替代。
- 同平台建单与 paid-claim 推进见 kb#27846；库存批次锁定见 kb#27851。
- 同平台 `POST /api/orders/status/` 的同型存在性 oracle 为不同入口、同一根因。
- 本条已由 task#213 / finding_id=2656 复核：字段名更正为 `siteAssertion`，并补齐「伪 token 与无 token 响应 md5 同构」的排他性判据。