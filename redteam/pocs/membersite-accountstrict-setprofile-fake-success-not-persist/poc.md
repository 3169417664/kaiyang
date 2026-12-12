# MemberSite /api/AccountStrict/SetProfile：「假成功」判据与证否

## 结论
该端点的成功信封**恒真**：`{"errorCode":0,"success":true}` 不代表写入发生。
实测回读显示档案字段未变化 ⇒ 「资料篡改 / 越权写」在此写入面**不成立**（negative）。

## 三态判据
| 步骤 | 观察 | 解读 |
|---|---|---|
| 写入 POST SetProfile | 200 + `errorCode:0` | 不可作为成立依据 |
| 回读 GetProfile | 字段与原值逐字相同 | **证否**（未落库）|
| camelCase vs PascalCase | 两种命名都回 0、都不落库 | 成功信封与字段受理无关 |
| 对照 ResetPasswordV2 | 改密真实生效、旧口令失效 | 排除"整站写入都坏" |

## 复用建议
- 遇到 MemberSite 系（`/api/AccountStrict/*` + `.EA.*` Cookie + `x-site-id`）时，先跑本三步再决定是否深入；
- 该族真正的可用写面是 `ResetPasswordV2`（kb#28958，仅凭会话即改密）；
- 路由存在性可用 GET 405 + `allow: POST` vs 404 做 oracle（kb#28946）。

## 常见失败原因
1. 只信 errorCode；2. 把 PerimeterX 114 挑战页当业务回显；3. 漏 `x-site-id` 导致跨品牌路由。