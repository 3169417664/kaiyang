## 问题
两类常见探针会产生**结构性假阴性**：

### 1. 表达式注入：`${7*7}` 在「统一空信封」观测点上不可分辨
- 目标端点若对「非法/不存在的业务键」一律返回同一个空快照（如 `{"code":7,"msg":"none snapshot"}`），
  则 `${7*7}` 求值成 `"49"` 后**仍然不是一个合法的业务键**，返回同一个空信封 → 与未求值逐字节同 sha。
- 结论：`${7*7}` 同 sha **不能**证明「未被求值」。

**判别型载荷（改用会改变控制流或抛异常的表达式）：**
```json
{"<Integer字段>": "${7/0}"}          // 未求值 → Jackson InvalidFormatException（原样回吐 java.lang.Integer 绑定异常）
                                     // 已求值 → 除零 → SpelEvaluationException / ArithmeticException（不同信封）
{"<String字段>":  "#{'artx'.substring(99)}"}   // 已求值 → StringIndexOutOfBoundsException
{"<String字段>":  "${T(java.lang.Runtime).getRuntime()}"}  // 已求值 → 类型转换/访问异常，措辞独特
```
读法三态：
| 响应 | 判读 |
|---|---|
| 原字段类型的 Jackson 绑定异常（含 `java.lang.Integer` / `START_OBJECT` / `InvalidFormat`） | 未求值，安全 |
| `SpelEvaluationException` / `ELException` / `ArithmeticException` / `StringIndexOutOfBounds` | **已求值 = 命中** |
| 业务返回（如 `code:1 "xxx not exit"`） | 表达式被求值且结果进入了业务层 = 命中 |

### 2. Jackson 多态：`@class`/`@type` 投在 final 具体类型字段上无效
- Jackson default typing 只对 `Object` / 接口 / 抽象类型 生效。若 DTO 字段是 `Long`/`Integer`/`String`（final），
  `{"clusterId":{"@class":"java.lang.String","val":"artx"}}` 只会得到：
  `Cannot deserialize value of type 'java.lang.Long' from Object value (token 'JsonToken.START_OBJECT')`
  —— 这是**普通对象绑定失败**，不是类型信息未被识别的信号。
- 真正的多态信号（出现任一即高价值）：
  - `InvalidTypeIdException: Could not resolve type id 'xxx' as a subtype of ...`
  - `ClassNotFoundException` / `JsonMappingException: ... (through reference chain: ...)` 里带出 `type id`
  - 传 `{"@class":"java.util.HashMap", ...}` 时字段竟然绑定成功（说明容器被当成 Object 接受）
- 判据收紧：只有 DTO 里存在 `Object` / 接口 / 泛型擦除点，或响应出现 `InvalidTypeId` 措辞，才可判「开启了类型信息」。

### 3. 顺带：前置门会吞掉所有反序列化探针
若某端点的门禁响应对**任何 body**（含 `{}`、含 `{"@class":...}`、含纯文本）都返回同一 sha
（本次实测 `112B / {"code":-1,...,"Try again later"}` 在 update / group/update / batch/update / batch/import 四端点、空体与带体共 9 次复现同枚），
则该门在 JSON 反序列化**之前**执行，此端点**不能**承载任何 Jackson / 表达式 / 类型混淆探针，
其「同 sha」结论只能判「handler 之前被拒」，不能判 handler 不存在。选观测点时必须先用「一个必然导致 Jackson 报错的最小畸形体」验证绑定层可达（本次用 `{"clusterId":[1]}` 得到 `MismatchedInputException` 才确认 follow 端点可观测）。