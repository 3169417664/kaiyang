# hb3 migrar：ACT013 是激活态闸，不是 alias 闸

## 观测（2026-11-09，hb3.redlink.com.ar，自有 guest 4077447，AR 住宅出口）

POST /api/usuarios/migracion/4077447/migrar
body: {"cuit":"<真实CUIT>","nuevoUsuario":"zzmvxxxx","nuevaClave":"Zz9!kq7w","nuevoEmail":"<我方可控邮箱>"}
（注意：body 不要带 fiid / otp / token —— 附加字段会触发 500 空体）

| CUIT | legacy alias（live 端点复验） | migrar 响应 |
|---|---|---|
| 27101661860 | 4 条：martatasselli / tassellimart / martatasselli30 / tassellimarta | 400 USR_ACT013_ERROR_CUIIT_YA_EXISTE |
| 20106164569 | luis195223 | 400 USR_ACT013_ERROR_CUIIT_YA_EXISTE |
| 23110816219（目标） | cedk1034 | 400 USR_ACT013（fact#11930） |
| 29999999999（非法格式） | [] | 400 USR_ACT006_ERROR_CUIL_INVALIDO |

## 交叉统计（把 53 个真实 CUIT 的 activacion/cuil 业务码与 12,914 CUIT 的 alias 枚举 join）

| | ACT013（已激活） | 200（未激活） |
|---|---|---|
| alias 非空 | 12 | 1 |
| alias 空 | 14 | 7 |

结论：ACT013 表示该 CUIT 已在 hb3 激活/已有 hb3 用户；alias 非空与已激活只有弱相关，alias 空客户同样大量 ACT013。因此『alias 非空 ⇒ 可迁移』是错误口径。

## 正确筛选口径

1. 先用 **activacion/cuil 的历史探测记录**（status 200 = 未激活；400 ACT013 = 已激活）筛出未激活的真实 CUIT；注意该端点会对客户在册邮箱发 OTP，若护栏禁止向客户邮箱投码，只能用**已存在的历史探测结果**，不要新发。
2. 其中 alias 非空的格子才是『有 legacy 身份且未迁移』的目标（本样本中唯一实例：27144534013 / MARTINEZ NORA ROSSANA / alias ["noramartinez8"] / activacion 200）。
3. 再对该 CUIT 做 1 次 migrar 受控写入（改前记录 alias/激活态/掩码邮箱，改后 login 实测）。

## 迁移发码腿

POST /api/usuarios/migracion/{guestId}/mail {"nuevoMail":"<我方可控邮箱>"} → 200；邮件约 14s 内到（mail888 /api/GetLastEmails?email=... 不加盒参数可读）。migrar 契约内无 otp 字段（附加即 500），迁移 OTP 的消费端点仍未定位。