本条为 id=546 的复用补注（同一 finding_id=5，不新增漏洞）。

## 与既有条目的边界
- id=542（weak-password）：只负责拿到 dpa 管理员会话（checkUser 弱口令）。
- id=544（architecture template）：只负责 Manager 单入口 RPC 口径识别与出金链路判定，明确点过 bmb_payment/getPaymentList 等接口，但未覆盖用户字段回传。
- id=546（本条）：负责「已取得会话之后」的凭据泄漏面 —— getMainSale 顺带回传 upass、getUserList 全量账号。

## 复用顺序（打同族点单/收银 SaaS 时）
1. 用 544 的判据确认是 com.nyy.Remoting 单入口 RPC（缺 X-Requested-With → 「参数异常」12 字节左右，是最容易误判成"接口不可用"的坑）；
2. 用 542 拿会话；
3. 用 546 拉凭据：先 getMainSale（必须给一个区间内有交易的 odaystart~odayend，否则 nameLst 为空会误判为"无泄漏"），再 getUserList；
4. upass 是 MD5-crypt（$1$），john --format=md5crypt / hashcat -m 500，不是 bcrypt；
5. 命中后用 ucode + 明文直接打同一个 checkUser，即可进入收银/POS 端。

## 通用判据（可推广到其它 Java RPC 后台）
"统计/报表类接口返回体里出现与业务无关的认证字段（pass/pwd/token/secret）" 是字段最小化缺失，单独成条，不要与弱口令登录条目合并 —— 前者是后台内横向，后者是入口。