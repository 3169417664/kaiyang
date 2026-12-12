# Jackson 绑定先于会话过滤器 —— 可利用性判定矩阵

## 现象
资金写面（如提现）返回裸 Jackson 异常，含 `reference chain: com.x.to.request.XxxInfo["field"]`，且**完全不带 Authorization** 也能触发；同信封合法体却回 401。

## 门序定性（必做双向对照）
- 零凭据 + 类型错体 → 400 裸 Jackson（绑定已执行）
- 零凭据 + 合法体 → 401 会话门
- 不带加密信封 → 400 `encryption.required`（加密门最前）
⇒ 门序：加密门 → **Jackson 绑定（无鉴权）** → 会话门 → 业务门

## 六族升级测试（全负才能收口为 low）
1. **原生反序列化**：明文投 `ACED0005` + 伪造类描述。若回 `decryption.err`/UTF-8 错，则死在解密后校验层，非 `ObjectInputStream` → 无 gadget 面。
2. **XML/XXE**：明文换成含 DOCTYPE 外部实体的 XML，分别在 `Content-Type: application/json` 与 `application/xml` 下各发一次。若同为解密错，则非 JAXB/XML 通道。
3. **Jackson DefaultTyping**：`{"amount":["java.math.BigDecimal",100]}` / `{"amount":["java.lang.Runtime",{}]}`。若只报 `out of START_ARRAY token`、无 `missing type id`/`Unexpected token (VALUE_STRING)`，则未开 DefaultTyping → 不能靠 `-PTH` 拉 gadget。
4. **路径归一化绕过滤器**：`//path`、`/./path`、`/%2e/path`、`path;`、`path;.js`、`path%20`、`Path`、`path/.`、`path%2f`。逐条与合法体配对；只有出现零凭据 `业务门`（如余额门）才算绕开。
5. **身份载体位置**：不带 Authorization，把 token 放 `body.token/accessToken/sessionToken/Authorization/authorization/sessionId/session/jwt/auth`、`body.customerId`、`X-Authorization`、`Cookie`、`Bearer ` 前缀、引号包裹。全 401 = 严格绑定头会话；任一进入业务门 = 身份载体可被请求体控制（高价值）。
6. **分派与方法覆盖**：枚举版本标识字段（`check=v1/v2/v3/admin/internal/...`、缺省/null/整数）、`device` 取值、PUT/GET/PATCH、`X-HTTP-Method-Override`。若全 401 或统一 `http_method_not_support`，则无分派绕过。

## 字段预言机（补全 DTO）
对候选字段逐个传 `{"x":1}`：
- `Can not deserialize instance of <T> ... XxxInfo["f"]` → 字段存在，类型=T
- 静默后落到会话门/业务码 → 字段不存在（该类关闭 FAIL_ON_UNKNOWN_PROPERTIES）
- 整批未知键静默但已知键仍报错 → 说明不是 FAIL_ON 开关造成的差异，可放心用

注意 `currency`、`customerId` 这类前端可见但不在 DTO 内的字段是常见误导项。

## 定级口径
- 仅 DTO 结构 + 容器指纹（`weblogic.servlet.internal.ServletInputStreamImpl`、`BehaviorRequestWrapper$1`）→ **low**，是测绘面而非动账绕过。
- 出现零凭据业务门/资金动作/身份载体可控 → 立即升级并转 critical 链路。

## 关键坑
- 同族网关不同动作鉴权模型可能完全不同：`/wps/relay/GCS_walletTransfer/` 由 `body.customerId` 决定操作账户（零凭据可指定他人），而 `/wps/transaction/withdraw` 严格绑定 Authorization 头。**不能把同族结论直接外推到另一个动作**，必须各自实测身份载体矩阵。
- 尾斜杠/`%2f` 可能只是把请求挪到"功能维护中(#543)"的模块，看起来"穿透了"其实什么都没做，不能当成绕过证据。
- 畸形明文（XML/原生流/空字节）在加密门之后可能统一死在 UTF-8 校验(`#132`)，这类阴性结论务必写清"死在解码层、未进入解析器"，否则后人会重复试。