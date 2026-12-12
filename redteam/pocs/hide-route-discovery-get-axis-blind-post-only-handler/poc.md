# 隐藏路由发现：GET 全 61B 不能证明路由族不存在

## 症状
目标 /api 命名空间对所有未注册路径统一返回同长度同 md5 的 JSON NOT_FOUND（本例 61B
`{"error":{"code":"NOT_FOUND","message":"接口不存在。"}}`）。大量 worker 习惯只发 GET 做路由枚举，
把「GET 全 61B」写成「该路径族路由不存在」。

## 反例（实测）
```
GET  /api/payments/MG202611129AHDYNZR/prepare  -> 404  61B  NOT_FOUND
POST /api/payments/MG202611129AHDYNZR/prepare  -> 400  80B  VALIDATION_ERROR {"message":"订单查询码不能为空。"}
```
同一 URL，只换方法就从「路由不存在」跳到业务校验错误。说明：
1. 路由模板 `/api/payments/:orderNo/:action` 真实存在；
2. 该站存在**按方法分派的自定义路由层**，方法不符直接落主层兜底（不返回 405）；
3. **GET 只对 GET-only handler 有鉴别力，对 POST-only handler 零鉴别力**。

## 正确做法
路由枚举必须 **2N 预算（每路径 GET + POST 各一发）**，不能把两轴合并成 N。
判据分层（比 61B 更细，出现即「模板存在且参数被解析」）：
- `ORDER_NO_INVALID`（路径参数格式门）
- `TERMS_REQUIRED`（业务前置门）
- `ORDER_CREDENTIALS_INVALID`（凭据门）
- 订单终态码（如期/已支付）

## 附带收获：存在性 oracle 的两个方向
同一模块内可能并存两种设计，需分别判：
- **有差分**（易枚举）：真单+错码 403/114B `ORDER_ACCESS_INVALID` vs 假单 404/88B `ORDER_NOT_FOUND` → 订单号存在性 oracle。
- **已同形化**（安全）：真单与假单在同一道门返回逐字节相同响应（同字节数、同 md5）→ 无 oracle。
  判据必须**比对 md5 而非仅比对状态码/字节数**；本例 `TERMS_REQUIRED` 阶段真假单同 99B 同 md5。

## 证伪条件
若某路径 GET 与 POST 均落同一兜底桶，且该桶 md5 与「已知真实 handler 的方法不符响应」不同，
才能判该路径确实未注册。仅靠 GET 一轮阴性，不足以收口路由族。