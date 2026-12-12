# flex.ego.games flexepin 数组绕过（本地核销语义）

## 结论
- 通道 `flexepin` 在**标量**路径上已被管理员下线：`paymethod="flexepin"` 恒回 `200/67B` `{"code":1000135,"message":"Payment system not supported"}`。
- **数组**路径仍可达：`paymethod=["flexepin","corefy_iframe"]` 跳过标量白名单，进入本地券码核销 handler 并调用 Flexepin 上游。

## 实测回显（2026-11-10）
| 格 | 请求要点 | 响应 |
|---|---|---|
| A | `paymethod="flexepin"`（历史 fact#56902，11 格） | 1000135 / 67B / md5 f1dd65a74191 |
| B | `paymethod=["flexepin","corefy_iframe"]`, pin=15 位数字 | 200 / 118B / md5 0a23bd60c4a7 `401 - "{"error":401,"description":"Agent Invalid"}"` |
| C | `paymethod=["FLEXEPIN","corefy_iframe"]` | 同 B（md5 相同）⇒ 大小写不敏感 |
| D | `paymethod=["flexepin_bu"]` | 1000135 / 67B ⇒ 表内 vendor 名不可达，实际名是 `flexepin` |
| E | `pin=""` | 200 / 143B `400 - "{"error":400,"description":"Request does not conform to API schema"}"` ⇒ 本地零长度校验，pin 直达上游 |
| F | `pin`=17 位 | 同 B（本地无长度上限） |
| G | `amount=1` | 1000125 `Minimal deposit amount is 20 EUR`（不落行） |
| H | `amount=10000` | 1000126 `Maximal deposit amount is 1000 EUR`（不落行） |

账本反查（`POST /en-ie/user/history/finance`, type=deposit, 2026 全年）：
```
{"id":68710922,"title":"deposit","status":"error","amount":"20.00","paymethod":"flexepin","created":"2026-11-10 06:56:21"}
```
同表 `corefy_iframe` 对照行 `paymethod` 恒为 `"Cards"` ⇒ 命中 flexepin 而非 corefy 回落。

## 执行顺序（实测反推）
本地金额闸门(20~1000 EUR) → INSERT 订单行 → 调上游 Flexepin。

因此**每次通过金额闸门的尝试都会落下一条 status=error 的永久流水行**（空 pin 的 400 格同样落行），payload 无 alias、无法回读或修复 —— 与 finding#1175/#56871「本地订单行 INSERT 先于 PSP 调用」同族同根因。

## 危害与边界
- 当前：余额/奖金五项逐字节零漂移，`withdraw_allowed=0`，**不构成上分**。
- 卡点：站点侧 Flexepin agent 凭据失效（上游 401 Agent Invalid），属运营配置态。
- 该通道是站内唯一**无站外收银台 url、无 alias** 的本地核销语义（表单仅 16 位 PIN）；其余 PSP 通道必须真实付款才能上分。若上游凭据恢复，该路径即为「输入券码 → 本地直接记账」的上分通道。

## 未测（非阴性）
1. 单元素数组 `["flexepin"]` 是否同样绕过（决定是"需要共存一个合法元素"还是"数组形态本身即绕过"）。
2. pin 的 NUL / 路径穿越（fact#14459 的 `ERR_UNESCAPED_CHARACTERS`）在数组路径下是否仍成立。