# cluster/change-name 的 code:100 不是"绑定前外门"，而是绑定后的统一拒绝码 —— 不能作字段名 oracle

> 本条为 **2026-11-13 修正版**：原判读"code:100 是 controller 之前的固定参数门、change-name 结构性不可达"已被同一端点的既有实测证据推翻，下面只保留经得起复核的部分。

## 一、决定性对照（推翻"绑定前外门"）

同一端点 `POST /priapi/v1/holder-intelligence/cluster/change-name`，零凭据：

| body | 响应 |
|---|---|
| `{"clusterId":"test"}` | 200 / **564B**，Jackson `InvalidFormatException`，回显 `ChangeNameParam["clusterId"]` 为 `java.lang.Long` |
| `{"walletAddress":{"x":1}}` | 200 / **562B**，Jackson `MismatchedInputException`，回显 `ChangeNameParam["walletAddress"]` 为 `java.lang.String` |
| `{"chainId":1,"clusterId":29906415,"walletAddress":"0x…","clusterName":"MARK"}` | 200 / **136B** `{"code":100,"msg":"Invalid request parameters",…}` |
| `{"chainId":1,"clusterId":29906415,"walletAddress":"0x…","name":"MARK"}` | 同上 136B |
| `{"zzzUnknownProbe":1}`（零业务字段） | 同上 136B |
| 同上 + 伪造 `Authorization: Bearer eyJ…` | 同上 136B |

四发 136B 响应逐字节同 `sha16=c2baf968dd15a2d1`。

**判读**：类型错误原样吐 564/562B 的 Jackson 异常 ⇒ **反序列化确实先执行、且其异常不被 code:100 层包装**。因此 code:100 发生在 Jackson 绑定**成功之后**，是参数/业务校验层的统一拒绝码，不是绑定前的外门。零业务字段那发也不吐 `UnrecognizedPropertyException` ⇒ `FAIL_ON_UNKNOWN_PROPERTIES=false`，未知字段被忽略、全字段为 null，然后因必填校验失败落同一 code。

## 二、由此得到的可复用负面情报（这才是本条的价值）

**`code:100` 对「缺字段」与「值/权限不合法」共用同一信封，故不能作为字段名 oracle。**
在 change-name 上做错误驱动枚举 = 零信息增益（4 发实测无一跳变）。别再用换键名的方式去猜 `ChangeNameParam` 的字段。

## 三、change-name 未被证明不可达 —— 三条竞争假设（均未排除）

- (a) 真实字段名不在 `clusterName / name / newName / clusterNewName` 之内；
- (b) 字段名对但**值**未过校验（名称长度 / 字符集 / 敏感词）；
- (c) **归属校验**：测试用的 `walletAddress` 是现场自建的随机地址，它并不拥有被改的 `clusterId`（该 id 来自 `cluster/info` 匿名返回的 Rank-1 公开集群）。若服务端要求"只有该 cluster 的创建者能改名"，则无论字段名与值多正确都会恒定落 code:100 —— **这条能一次性解释全部四发（含零字段那发），且与"绑定后才拒绝"的时序吻合，是当前最简约的解释。**

要闭合该契约，只有两条不靠猜的路：
1. 触发 `UnrecognizedPropertyException` 以逼出真实属性名 —— 但 `FAIL_ON_UNKNOWN_PROPERTIES=false` 使它不发生（此路已封）；
2. 先取得一个**真正被自建地址拥有**的 cluster（若存在 create-cluster 类端点），再复测归属假设 —— 这是本条交接出去的唯一有效续做路径。

## 四、同轮仍然成立的结论（不受上述修正影响）

- **follow 是唯一可写路径**：`POST /cluster/follow {"chainId":1,"clusterId":29906415,"walletAddress":"<自建A>"}` → 200/93B `code:0 data=29906415`；`following/list?walletAddress=A` → 200/130B `{"code":0,…,"totalCount":1}`（sha16=b460293d807ee81e）。身份完全不参与。
- **写侧注入三维全阴性**：
  - `walletAddress` 加单引号 → code:0，且读回与干净地址**逐字节同 sha16**（服务端剥非 hex 字符归一化，引号在归一化阶段即被移除，不是注入）；
  - `clusterId` 传数组 `[29906415]` → 200/550B Jackson `MismatchedInputException`（`java.lang.Long` from `START_ARRAY`）；
  - `chainId` 传 2048 位数字 → 200/524B Jackson `JsonMappingException`（out of range of int）；
  - 无 SQL 报错片段、无布尔分叉、时延 0.53/0.72s 与正常写入 0.55s 同档（排除时间盲）。
- 写侧不校验地址格式（非法字符静默剥除而非报错）。

## 五、离线旁证（0 发包）

已落盘 373 份 JS bundle 中 `holder-intelligence/cluster/change-name` **只以路径常量形式存在**，无 `ChangeNameParam` 字段名、无 `clusterName/newName/walletAddress` 的请求构造代码 ⇒ 前端从未调用该接口，契约无离线可还原面。

## 六、边界

- change-name 四发均未出现 code:0 ⇒ "改名成功并把可控字符串写进公开可见字段（stored XSS）"这条链**前提未达成**，不是阴性封板，是不成立（未获得发送条件）。
- 写入仅作用于现场自建的一次性地址（1 次有效写入 + 1 次幂等重写），未触碰任何真实用户地址或第三方 cluster。