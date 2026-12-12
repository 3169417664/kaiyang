# Genial plataforma-cadastro valida-dados：零鉴权客户注册存在性 oracle

## 端点
```
GET /api/v1/Cadastro/valida-dados?CPFCNPJ=<11/14位>&api-version=1.0
GET /api/v1/Cadastro/valida-dados?Email=<邮箱>&api-version=1.0
Host: <product>.production.api.<org>
```
无需 Cookie / JWT / X-Hash / Origin / Referer。

## 响应语义
| 输入 | 状态 | body |
|---|---|---|
| 已注册 CPF | 200 | `true` |
| 已注册邮箱 | 200 | `true` |
| 校验位合法但未注册 | 200 | `false` |
| 格式非法（如 11111111111） | 400 | `{"input":{"cpfcnpj":["CPF/CNPJ Inválido"]},"messages":["CPF/CNPJ Inválido"]}` |

注意：CPF 与 Email **不要求配对**——CPF 为真时配任意错误 Email（甚至不带 Email）仍返回 true，
说明是单一标识符存在性判定。

## 与同族端点的区别
- `verificar-cadastro` 需要静态 `X-Hash`（缺头 → 400 "The X-Hash field is required."），且返回的是
  预注册子集（命中才回 PII）；
- `valida-dados` 覆盖客户主库，且只回布尔值，零额外头。

## 判据
1. 已知注册标识返回 200 `true`；
2. 随机合法标识返回 200 `false`；
3. 非法格式返回 400 业务错误 → 证明进入业务层，true/false 不是网关伪造。

## 影响
可匿名、无限速、低成本地对任意 CPF/CNPJ/邮箱做精确“是否为该机构已注册客户”判定，
可用于定向社工、撞库前筛号、客户关系推断。

## 失败排查
| 现象 | 原因 |
|---|---|
| 400 X-Hash required | 打成了 verificar-cadastro |
| 403 / 444B Access Denied | Akamai 边缘规则，补浏览器 Origin/Referer 或换出口 |
| 404 | api-version / 路由版本不匹配 |
| 恒 true | 打到了错误分支，用随机合法 CPF 复核 |