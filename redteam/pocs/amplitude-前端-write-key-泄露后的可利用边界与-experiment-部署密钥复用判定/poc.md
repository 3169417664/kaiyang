# Amplitude write key 泄露利用边界

## 利用矩阵（实测）
| 动作 | 端点 | 结果 |
|---|---|---|
| 写入事件 V2 | POST https://api2.amplitude.com/2/httpapi | 200 events_ingested=N（可任意 user_id/event_type/event_properties，支持批量） |
| 写入事件 legacy | POST https://api2.amplitude.com/batch | 200 |
| Identify | POST https://api.amplitude.com/identify | 需正确 payload；本质仍是写 |
| 读用户 | GET amplitude.com/api/2/usersearch (Basic key:key) | 403 Invalid API/Secret Key combination |
| 导出 | GET amplitude.com/api/2/export | 403 |
| 隐私删除 | POST amplitude.com/api/2/userprivacy/deletion | 404/需 secret |
| Experiment 评估 | POST api.lab.amplitude.com/v1/vardata (Authorization: Api-Key) | 真 write key 200 {}；假 key 401 |
| Experiment 旗标 | GET api.lab.amplitude.com/v1/flags | 200 []（无 flag_keys 无法枚举） |

## 判据
- 200 + events_ingested ⇒ 写入成立。
- 读接口 403 "Invalid API/Secret Key combination" ⇒ 只有 write key，利用上限=生产分析数据污染。
- lab.amplitude.com 真 key 200 / 假 key 401 ⇒ 该 key 也是 Experiment 部署密钥；若 vardata 返回具体 flag 值则是额外信息泄露，需按旗标内容评估。
- EU 区 api.eu.amplitude.com；US 区 api2.amplitude.com。

## 危害表述
可伪造用户行为、转化、漏斗与告警，误导运营；不能读客户数据、不能改实验配置、不能拿权限。