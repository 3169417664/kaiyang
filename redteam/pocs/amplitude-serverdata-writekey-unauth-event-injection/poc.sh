# Amplitude 生产写入密钥前端泄露 → 匿名事件注入（复现记录）

## 1. 泄露点

SPA 首页 HTML 第 19 行内联：

```
window.SERVER_DATA = '{ "AMPLITUDE_API_KEY": "<REDACTED_AMPLITUDE_WRITE_KEY>",
                        "FARO_API_KEY": "<REDACTED>",
                        "BASE_URL": "https://<API_HOST>", ... }';
```

- 同一配置块在同品牌多个子域（主站 + 子品牌 + /onboarding/* 落地页）重复下发，值相同 → 平台级同一把 key。
- 该 key 属 Amplitude **write key（api_key）**，不是 secret key；前端埋点必然可见，属设计层面的暴露面，风险来自 Amplitude 采集接口不校验 Origin。

## 2. 采集接口的鉴权行为

Amplitude v2 采集接口：`POST https://api2.amplitude.com/2/httpapi`

```
Content-Type: application/json

{"api_key":"<32位hex>","events":[{...}]}
```

- 只校验 api_key 是否存在且有效，**不校验来源域名/Referer/签名**；
- 因此任何持有 write key 的第三方均可写入，这是平台行为而非配置失误，故该类问题在"key 出现在前端"时必然可复现。

## 3. 实测请求与回显

### 3.1 单事件

```
POST /2/httpapi HTTP/2
Host: api2.amplitude.com
Content-Type: application/json

{"api_key":"<REDACTED>","events":[{"user_id":"probe-<rand>","event_type":"rb_probe_<rand>","event_properties":{"probe":"<rand>"}}]}
```

```
HTTP/2 200
{"code":200,"server_upload_time":<ts>,"payload_size_bytes":205,"events_ingested":1}
```

### 3.2 批量 50 条

```
HTTP/2 200
{"code":200,"payload_size_bytes":5990,"events_ingested":50}
```

### 3.3 阴性对照（关键，用于排除误判）

| 请求 | 回显 |
|---|---|
| 错误 key（deadbeef…） | `400 {"code":400,"error":"Invalid API key: deadbeef…"}` |
| 不带 api_key | `400 ... missing api_key` |

→ 说明接口确实在鉴权，我们命中的是"有效 key"，而非"接口无鉴权一律 200"。

### 3.4 读接口划边界

```
GET https://amplitude.com/api/2/usersearch?user=probe-<rand>
Authorization: Basic <api_key>:<api_key>
```

```
HTTP 403 {"error":{"http_code":403,"metadata":{"details":"Invalid API/Secret Key combination"}}}
```

`segmentation`、`export` 同样 403 → 泄露的仅为 write key，**不能读用户/事件数据**，影响收敛为"生产分析数据污染"。

## 4. 影响

- 伪造用户与事件、伪造转化/漏斗步骤 → 污染留存、漏斗、A/B、告警与经营看板；
- 可批量写入（单请求 50 条已验证），成本极低；
- 因无 secret key，未读取客户数据、未取得任何系统权限 → medium。

## 5. 修复建议

- 前端改用 Amplitude 的会话回放/代理方案或由后端签发短期凭据；
- 若必须保留前端 api_key，在 Amplitude 侧开启 ingestion 来源校验/限流，并对异常事件名做告警；
- 轮换已泄露的 key 并清理 probe 事件。