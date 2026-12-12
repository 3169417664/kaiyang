# 负面情报：sendsms 频控 × XFF × 网关可用性

## 判否流程（3 发即可收手）
1) 取码（可复用）：`GET /api/Exhibitionhall/otherCaptchaByRedis?phone=13800138000&rand_id=<rid>` → 本地 ddddocr 识别答案 ans（本例 rid=ok9ldh, ans=9572）。
2) send1：`POST /api/v1/sendsms`，body `mobile=13800138000&type=register&sms_verification_code=9572&rand_id=ok9ldh`，头 `X-Forwarded-For: 198.51.100.23`
   → 200 `{"code":0,"msg":"超过发送限制","time":"1794290714","data":null}`（69B）
3) send2：同 body，仅换 `X-Forwarded-For: 203.0.113.99`
   → 200 同上，md5 与 send1 完全相同（65a6e40280a0e6dbde331ceb6b6e7a87，含同一 time 值）

## 判据
| 观察 | 结论 |
| --- | --- |
| 两个全新 XFF 的回显逐字节相同（含 time） | 频控判定与 XFF / 客户端可控 REMOTEIP 完全无关，换 IP 不重置计数 |
| 同号 type=register 与 change_login_password 均回「超过发送限制」、type=login 对未注册号回 501「请先注册。」 | 最可能按手机号维度限频（inferred） |
| 全程无 500/Debug | 拿不到 application/common/library/sms/* 或 extra/sms.php 源码 |
| `POST /api/sms/send`（无 token、不校验图形码）同号 → 200 99B `发送失败，请检查短信配置是否正确` | 该部署短信网关在配置层不可用（观察；与 V1::sendsms 是否共用同一份配置未证，但同机同部署倾向一致） |

## 不要做的事
- 不要再换 XFF / 换代理出口 IP 试「绕过发送限制」（已证否）。
- 不要靠该部署真正收短信：网关配置错误，即使过码+未限频也发不出。
- 若未来网关被修复，`/api/sms/send`（无 token、免图形码、见 KB #10207）会立即变成短信轰炸面，需重新评估。

## 残余开放点
- 「超过发送限制」是纯手机号维度还是手机号+全局桶，需一条平台从未发送过的授权测试号码才能区分；当前无该号码，勿用陌生号试。
- Sms.php 与 V1::sendsms 是否共用 application/extra/sms.php 配置未证。

## 复现产物
/opt/artex/data/tasks/243/i11465/{xff_test.py, cap_*_*.png, send1_*.{hdr,body}, send2_*.{hdr,body}, smsapi_*.{hdr,body}, xff_runs_*.json}