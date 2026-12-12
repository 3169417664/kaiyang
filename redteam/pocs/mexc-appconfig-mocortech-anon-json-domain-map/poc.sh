# appconfig 静态配置分发主机匿名可读（App 动态配置 / 备用域名地图）

## 一句话
交易所 App 常用一个独立配置域（CloudFront + S3）下发动态配置。若 `/app/` 前缀下的 JSON 对象
是 public-read，匿名者无需任何凭据即可读取：备用/分流前端域名、各国家 API 前缀、推送通道、
真实设备 ID 样本、免风控页面白名单等内部运营信息。

## 前置条件
1. 已定位配置分发域（形态常见：`appconfig.<corp>.com`、`appcfg.<corp>.com`）。
2. 配置对象放在固定前缀（本例 `/app/`），且对象 ACL 为 public-read。
3. 知道或能猜出对象名。S3 目录列举关闭时，仍可直接 GET 已知 key。
4. 零账号 / 零 Cookie / 零签名。

## 复现请求

```http
GET /app/appOriginalConfigure.json HTTP/2
Host: appconfig.mocortech.com
User-Agent: <浏览器 UA>

HTTP/2 200
content-type: application/json
server: AmazonS3
cache-control: public,max-age=...

{"mainHosts":{"1":"https://<备用前端域 A>","3":"https://<主站域>"},
 "backupHosts":[{"host":"https://<备用域 B>"},{"host":"https://<备用域 C>"}],
 "recycleConfig":{"duration":6}}
```

```http
GET /app/appCommonConfigure.json HTTP/2
Host: appconfig.mocortech.com

HTTP/2 200 (41435 bytes)
"jpushConfig":{"cn":{"defaultPushConnHost":"<推送主机>","defaultPushReportURL":"https://<推送主机>:8443"}}
"appLogTasks":[{"taskId":"1","deviceId":"<真实设备ID样本>"}]
"riskVerifyWhiteList":{...}
"headerFilterDomains":["<静态域1>","<静态域2>",...]
```

```http
GET /app/appUrlConfigure.json HTTP/2
Host: appconfig.mocortech.com

HTTP/2 200 (72967 bytes)
# 含各业务线 API 前缀、测试网地址（如 futures.testnet.<主域>）等
```

## 判据
| 观察 | 结论 |
|---|---|
| 200 + `application/json` + `server: AmazonS3` | 配置由对象存储直出 |
| 响应体含 `mainHosts` / `backupHosts` | 拿到备用/分流前端域名地图 |
| 响应体含 `jpushConfig` / `appLogTasks.deviceId` | 拿到推送基础设施与真实设备 ID |
| 响应体含 `riskVerifyWhiteList` / `headerFilterDomains` | 拿到风控豁免页面与静态域白名单 |
| 同主机非白名单对象 403 `AccessDenied`（S3 XML） | 泄露是对象级 public-read，不是主机开放 |
| `/` 或目录路径 403 | 不要误报“目录可列举” |

## 对象名枚举思路
1. 从目标 APK / 小程序 / 前端 bundle 中 grep：
   `appOriginalConfigure.json`、`appCommonConfigure.json`、`appUrlConfigure.json`、
   `*Configure.json`、`config.json`、`app-<env>.json`。
2. 只发 GET，串行 ≥1s；403/404 都是正常阴性。
3. 命中一个对象后，同目录的兄弟配置通常同样 public-read，优先按同前缀扩展。

## 失败常见原因
- **全 403**：对象不是 public-read；或需要 Referer/签名（此时先看前端请求是否带签名参数）。
- **403 但响应是 HTML**：撞到了 CloudFront 自定义错误页或 WAF，不是 S3；换直连/换 UA 再试。
- **200 但内容是 SPA 首页**：静态托管做了 catch-all 回落，不能当配置泄露；判据必须是 JSON 且含预期键。
- **拿到的是缓存旧版**：配置带 `cache-control`，可加随机 query 或换边缘节点复测。

## 影响与后续
- 备用域名可用于确认“封锁绕过/分流”基础设施，后续对这些域做同源 API 测绘。
- `riskVerifyWhiteList` 可指导风控绕过测试的关注面（KYC/passkey/提现/删号等）。
- `headerFilterDomains` 暴露内部静态域与业务域，可作为资产测绘的种子。
- 真实设备 ID 只是样本，不要用于伪造他人设备；仅用于理解上报格式。