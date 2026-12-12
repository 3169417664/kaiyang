# 更正：hacetecliente onboarding Personalizacion 写入的归属

## 结论（二元）

- 写入目标 **既不是路径 id_persona，也不是 persona**，而是 **会话/origen 作用域**。
- 同一 persona 的另一条新会话读不到该行（PUT /personas/sucursal 仍 `500 ... "personalizacion" is null`）。
- 因此：
  - 「知道一个真实客户 DNI 就能篡改其办卡网点/通知方式/缴费方式」**不成立**；
  - 「同一 session 换路径 id 即跨 persona 写入」**不成立**（路径 id 完全不参与、也不校验，连不存在的 id 也会 201）；
  - 实测到的只是一个**低影响写原语**：匿名会话可对自己的 onboarding 会话草稿做真实 DB 写入，并被同会话的 `PUT /personas/sucursal` 消费。

## 复现矩阵（测试夹具 persona 9981533 / DNI 88888888，均非真实客户）

| # | 会话 | 动作 | 结果 |
|---|---|---|---|
| 1 | S1 | PUT /personas/sucursal {"codigo":1} ×2（间隔 2.6s） | 500 / 512B `"personalizacion" is null` |
| 2 | S1 | POST /personas/990000124/personalizacion（不存在 id）合法 4 键信封 | 201 / 0B |
| 3 | S1 | 12s 后 PUT /personas/sucursal | **204** |
| 4 | S6（新会话，同 persona） | 基线 PUT → POST path 990000125 → PUT | 500 → 201 → **204**（2/2 复现） |
| 5 | S5（新会话，同 persona，未写） | PUT /personas/sucursal（S6 写后复测） | **500 NPE** |
| 6 | S1 | PUT {"codigo":9999} / {"codigo":0} | 404「No se encontró la sucursal para el código '9999'」/ 500「'codigo' debe ser mayor que '0'」 |

## 读通道（不可用）

`GET /personas/{id}/personalizacion` 在 F5 ASM 的 URL×方法策略内：带/不带 session-id、尾斜杠、`?x=1`、`//`、`.` 段、`;`、OPTIONS、HEAD、PUT `{}`、`%63`/`%7A` 编码、`//personas`、小写方法 `get` → 全部 200/9819B text/html「Solicitud Rechazada」。
大小写变体 `/personas/{id}/Personalizacion`、`/PERSONAS/...`、`/api/v1.0//personas/...` 能过边缘但后端 Spring 404（路由大小写敏感，边缘却按大小写不敏感的关键词放行，口径不一致但不构成可用绕过）。
前端 bundle（i6271/main.js、i6543c/chunks）对 `personalizacion` 只有 POST 调用，无 GET 调用。

## 给后续 worker 的边界

- 不要再用 `GET /personas/{id}/personalizacion` 作为读通道（边缘封死 + 前端无此调用）。
- 不要把 201 当作「已篡改目标客户数据」；判落库必须用**同一会话**的 `PUT /personas/sucursal` NPE→204 差分，且**换一个同 persona 的新会话做阴性对照**（应仍 500）。
- 唯一残留升级点：onboarding 收尾（aceptacion/提交）阶段是否把会话草稿并入客户记录 —— 未验证。