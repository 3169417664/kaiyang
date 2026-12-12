# 结论（负面情报，别再走）

`GET /api.php?act=refund&pid=<任意>&key=<任意>` 恒回 `200 / 40B / md5 8e54e33e35f0e3ee5ff910885ef738e1 / {"code":-3,"msg":"商户ID不能为空"}`，**并且与 pid 取值完全无关**（pid=1 / pid=1001 / pid[]=1 / 完全不传 全都同字节）。

此前把这一现象解读为「refund 是独立注册方法、不读 pid、商户标识取自另一入参名、绕过 verifyMerchant 前置链、是本机唯一不同源的鉴权入口」。**该解读是错的**，成因是参数位置错配：

- `act` 只从 **GET query** 取（`$act=isset($_GET['act'])?...`）；
- refund 分支内的商户标识只从 **POST body** 取（`intval($_POST['pid'])` / `daddslashes($_POST['key'])`）。

所以「act 在 query、pid/key 在 query」时，`$_POST['pid']` 为空 → 部署版显式空值判断命中 → 40B「商户ID不能为空」。它根本不是另一套鉴权门，就是「你没把 pid 送到它读的位置」。

# 正确打法（契约形态）

```bash
H='https://fe.i6ls.com'; UA="$ARTEX_UA"; K0=$(printf '0%.0s' $(seq 1 32))
# act 在 query，其余全在 POST body
curl -sS -k --noproxy '*' -A "$UA" -X POST "$H/api.php?act=refund" \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data "pid=1001&key=$K0&money=1.00&trade_no=<单号>"
```

实测落点（全部落在 verifyMerchant 主链两条已标定基线上，无第五态）：

| 形态 | 结果 |
|---|---|
| `act=refund`(query) + body `pid=1&key=32×0&money=1.00&trade_no=…` | 200 / **37B** / md5 `75687568470d5a56cc861e96906604bf` / 「商户ID不存在」 |
| 同上 `pid=1001` | 200 / **38B** / md5 `b3119e374cfb76e05767502cf6ab7a8d` / 「商户密钥错误」 |
| 同上 `pid=1000` | 200 / 38B / 同 md5 |
| `act=refund&pid=1001&key=…` **全走 GET** | 200 / **40B** / md5 `8e54e33e…` / 「商户ID不能为空」←假象 |
| `act` 放 body、无 query act | 200 / 27B / md5 `70035b51…` / 「No Act!」（8 发全同） |
| `act=refundapi`（开源模板里另一条弱鉴权 `key==md5(trade_no.SYS_KEY.trade_no)`） | GET/POST 两位置均 27B「No Act!」→ 部署版未注册 |

关键判据：**order 号校验严格在 KEY 校验之后** —— `pid=1001` + 错误 KEY 下，`trade_no=自有实单` 与 `trade_no=同长不存在单` 回包同 38B 同 md5，退款面不泄露订单存在性、不回吐金额/状态。零凭据不可越过 KEY 门。

# 复用要点

1. 打这个站的 legacy `/api.php`，**先分清每个 act 读 GET 还是 POST**：`query/settle/order/orders` 读 `$_GET`，`refund` 读 `$_POST`；`act` 本身永远只在 GET。
2. 看到 40B「商户ID不能为空」**不要**记成「独立鉴权入口/鉴权偏离」，那是位置不对。
3. 想验 refund 的鉴权强度，最少只需上面两条（pid 存在 + pid 不存在）就够——都落 37B/38B 就是同源。
4. 开源参考实现 `/root/artex/data/sessions/conv-5941/epay_src/Epay-main/api.php` 可读参数名与位置，但**部署版多一道显式空值判断**，别把模板代码当部署版。其 refund 分支另含两道业务开关 `$conf['user_refund']`（未开启 → `{"code":-4,"msg":"未开启商户后台自助退款"}`）与 `$userrow['refund']==0`（→ `{"code":-2,"msg":"商户未开启订单退款API接口"}`），均排在 KEY 门之后，零凭据观测不到，属未验证面。

# 证伪条件

若第四态另有根因，则「GET 下 40B」与「act 走 query + pid/key 走 POST 下 37B/38B」不会如此整齐互斥；若 refund 与主链不同源，则 pid=1 与 pid=1001 应出现除 37B/38B 之外的第三种文案。两条件实测均未出现。