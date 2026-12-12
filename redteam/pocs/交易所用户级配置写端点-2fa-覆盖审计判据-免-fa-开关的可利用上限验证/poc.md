# 交易所用户级配置写端点 2FA 覆盖审计判据

## 适用
目标为交易所/金融类 App 的网关（/v1/...），已拿到任意普通用户 token，发现某配置写端点不要求 faResultId/短信码。

## 步骤
1. **离线枚举**：从 Swagger/OpenAPI（docs_*.json）提取所有 POST/PUT/DELETE，筛 path 含 setting|config|switch|trigger|notify|order-confirm，检查 requestBody schema 是否声明 faResultId/googleCode/dynamicCode/safePwd。没有的列为候选。
2. **实测持久性**（对自控账号，限速 ≥3s）：
   - GET 基线 → POST 写入（无 fa）→ GET 回读 → POST 反向 → GET 回读。
   - 判据：code:0 且回读翻转 = 持久生效；仅响应回显但回读不变 = 未生效。
3. **跨用户判定**：同一写请求加 `?userId=<他人/不存在uid>` 与 body `{"userId":...}`；读回状态看是"本人被改"还是"报错/他人被改"。本人被改 = 参数被忽略、身份取 token、非 IDOR。**不要**用 user-id/account-id 请求头——网关常统一 499。
4. **面收敛**：对 path 变量做 fuzz（bogus-trigger、security、fa、withdraw…），全 404 说明只有具名端点，无泛化设置控制器；从 OpenAPI 全量核对一遍。
5. **相邻安全写探针**（判可利用上限）：DELETE 提现地址、setAntiFishingCode、updatePasswd、updateBindEmail、unBindGoogleAuth 等，缺 fa/码时是否报"不可为空"——报错即 2FA 覆盖到位。
6. **结论口径**：若只能改本人通知/确认弹窗类开关 → 影响=配合已泄露 token 静默降低受害者感知，不构成账户接管/资金控制/服务器权限，不硬推。

## 实测样例（BitradeX）
- `POST /v1/future-u/user/user/setting/notify/profit-trigger/update?enable=false` → `{"code":0,"data":false}`，GET 回读 false，反向还原。
- `POST /v1/event-contract/event-contract/setting/order-confirm {"orderConfirmEnabled":false}` → code:0，GET 回读 false。
- 上述请求加 `userId=999999999999999797` 仍改本人 → 非 IDOR。
- `DELETE /v1/spot/wallet/withdraw/address/{id}` → `{"code":1,"msg":"faResultId 不可为空"}`。
