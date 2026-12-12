## 现象
POST /hall/api/finance/pay/offlineOrderV3（chipher 信道，p4 头 fingerprint='' / device_id / cache='1'）：
- `{"money":1}` → 200 / 97B `{"errorCode":41050,"code":0,"msg":"解析包异常(error : 08e464eed4caa2b1)"}`
- `{"money":"1"}` → 200 / 74B `{"errorCode":41050,"code":0,"msg":"支付方式错误"}`
- `{"money":"1","paymentid":"120093"}` → 97B 解析包异常
- `{"money":"1","paymentid":120093}` → 74B 支付方式错误

## 判据
- 97B「解析包异常」= 请求未通过 Go struct 的 JSON unmarshal（报文层）
- 74B「支付方式错误」= 已进业务层
- 68B「非法金额」（`{}` 空对象）也是业务层 —— 所以「解析包异常」不是字段缺失，而是**类型不匹配**

## 关键坑
这是**联合条件**：money(string) 与 paymentid(number) 必须同时正确。
只改其中一个是测不出分叉的（会误导成「假设不成立」）。做类型矩阵时必须一次改一个字段但保证其余字段已经是正确类型，或直接用「最小可通体」起底再逐个加键。

## 全量修正体（可穿透 unmarshal，2026-11-09 实测）
```json
{"paymentid":120093,"receive_id":0,"money":"1","payCurrency":"CNY","mergeStatus":1,"pnt":"NORMAL","payEntryId":105001002,"name":"Artex","payAddress":"","memberReduceMode":0,"activeConfig":{"discountCouponId":""}}
```
→ 200/74B「支付方式错误」（结构全通过、卡在通道解析层）

## 卡点性质（后续接手者的起点）
「支付方式错误」不是参数枚举问题：payTypeSetting 的 21 条通道扁平且无 merchCode，payListV4 的 data.list[].list 为空、payTypeV5 的 payKind.list 为空 —— transfer 型「已加载通道对象」（前端 zv() 里 `(n ? C.transfer.paymentid : t.paymentid) ?? 0` 的 n = D.transfer）在客户端语境下拿不到，故 mergeStatus=+!!n 恒 0、paymentid 恒回落到 t.paymentid。要走这条链，必须先从别的读面拿到真实通道对象的 paymentId（如 payInfos 对 transfer 型 type 的响应，历史实测 data:null）。