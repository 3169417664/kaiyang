## 前端真实调用（chat-fly 坐席 ruleConfig 的 approvalOpt）

```js
const optFlag = cApi.getValue('approvalRst');           // 'SUCCESS' | 'FAIL'
const bizInfo = cApi.getValue('bizDataGroup');
const params = {
  approvalId: bizInfo.appealOrderId,                   // 仲裁单号（Long）
  approvalStatus: optFlag,                             // 仲裁结果
  operator: `cs_${$inject.api.inject.loginUsername()}` // 操作人（服务端不校验）
};
if (val && val.trim()) params['opinion'] = val.trim();
await $inject.api.inject.axiosRequest('/api/v1/tms/customer_service/approval', params);
```

同脚本 order 查询：`axiosRequest('/api/v1/tms/customer_service/order_info', { orderNo })`。

## 三方集成配置（明文，来源 chat-fly 坐席 get_config → third_party_app_config）

```json
{"appId":"O7UIH28ZE9F5MM9YLHO0C8U4","appSecret":"<redacted>",
 "endpoint":"http://<tms-nodeport>:31081","isEnable":true,"ruleConfig":"[...]"}
```

## 实测错误演进（/svc v3 + appid md5 签名，http 80 即可）

| 请求体 biz | HTTP | body |
|---|---|---|
| operator 任意串 | 400 | {"code":-1,"msg":"仲裁结果不能为空,数据id不能为空"} |
| + approvalStatus=SUCCESS | 400 | {"code":-1,"msg":"数据id不能为空"} |
| + approvalId=2099999999999999999 | 500 | {"code":23004,"msg":"记录不存在"} |
| approvalStatus=1 / success | 400 | {"code":10023,"msg":"参数错误或类型不正确"} |
| approvalId=BO…（非数字） | 400 | ServiceComb: Cannot deserialize `java.lang.Long` … com.abg.trade.api.dto.ApprovalTempRequest["approvalId"]；tms-service.TmsCustomerServiceEndpoint.approval |

## 利用边界

- 认证只认共享 appSecret，不认调用者身份/客服账号；operator 可伪造 → 具备任一租户 secret 即可冒充客服提交"仲裁成功/失败放币"。
- 但仍需一个合法仲裁单号（snowflake 级 Long，不可枚举）；对不存在 id 只会 23004，不会产生副作用。测试时务必只用自建/零资金对象，切勿对真实在申诉单执行。