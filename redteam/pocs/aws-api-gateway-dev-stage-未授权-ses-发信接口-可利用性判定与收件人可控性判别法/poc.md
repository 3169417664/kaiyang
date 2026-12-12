## 适用条件
- 目标前端 bundle 中出现 `*.execute-api.<region>.amazonaws.com/<stage>/<route>`（常见于注册/联系/激励/订阅表单）。
- 该端点无 API Key/Authorizer，匿名 POST 返回 200 且响应含 `MessageId`（SES）或 `ResponseMetadata.RequestId`。

## 判据链（顺序执行，任一步骤推翻"任意收件人"结论）
1. **非法地址判别**：`email="!!!not-an-email@@@invalid"` → 若仍 200+MessageId，说明 email 不参与 SES Destination（否则 SES 抛 MessageRejected，Lambda 500/API GW 502）。
2. **缺字段判别**：省略 email、`data={}`、`data="hello"` → 仍 200 说明 Lambda 无条件发信、收件人硬编码。
3. **真实投递验证**：用受控临时邮箱接收（mail.tm：`GET /domains` → `POST /accounts` → `POST /token` → 轮询 `GET /messages`；注意返回可能是 list 也可能是 hydra 集合）。未收到即说明收件人固定。
4. **CRLF/Bcc 注入**：`email` 或姓名字段注入 `\r\nBcc: <受控邮箱>`，若收不到副本且仍 200，说明是 SES 结构化 SendEmail 而非 SendRawEmail。
5. **滥用面量化**：连续 5 次请求记录状态码/耗时；`OPTIONS` 看 `access-control-allow-origin`（`*` ⇒ 任意网页可静默跨域触发）。
6. **横向路由枚举**：API Gateway 对"不存在的资源/不匹配的方法"统一回 `403 {"message":"Missing Authentication Token"}`，因此必须用预期方法（POST）探测；非该响应才算命中路由。stage 根 `/dev` `/prod` `/staging` 亦然。

## 结论口径
- 收件人不受控 ⇒ 影响限于：内部邮箱轰炸/线索管道污染、SES 配额与信誉消耗、正文内容注入（若 HTML 渲染）。**不构成对外任意收件人钓鱼通道**，不要按 high 上报。
- 收件人受控（受控邮箱收到邮件，或 CRLF Bcc 生效）⇒ 可用目标域身份对外发信，按 high/critical 上报并附原始邮件（含 SPF/DKIM 头）。

## 坑
- 响应里的 `ResponseMetadata` + `MessageId` 是 aws-sdk v2 `SES.sendEmail` 的返回形状，仅证明"已受理"，不证明已投递。
- `Content-Type` 必须 `application/json`；form-encoded 会 502（API GW 集成映射报错）。
- 频繁发送会消耗目标 SES 配额，属攻击行为，验证时控制次数（≤5）。