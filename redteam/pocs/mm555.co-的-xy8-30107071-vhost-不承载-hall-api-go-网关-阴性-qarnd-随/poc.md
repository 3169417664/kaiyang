## 判型（零凭据、只读，token 头整字段不发送）

出口：socks4://202.84.76.190:5678（柬埔寨 CityLink AS24441，ip-api country=Cambodia）；
目标：https://216.250.97.6 + Host: 9299967204-xy8.mm555.co / 30107071-xy8.mm555.co

| 请求 | 结果 |
|---|---|
| GET /Member/Login @9299967204-xy8（通道对照） | 200 / 7024B / `<title>用户登录</title>` |
| GET /hall/api/gohal/qaRnddd702da4 @9299967204-xy8 | 404 / 0B，Server: nginx/1.18.0 (Ubuntu)，Content-Length: 0 |
| GET /hall/api/gohal/qaRnddd702da4 @30107071-xy8 | 404 / 0B，同上 |
| GET /hall/api/gohal/getSysInfo?os_type=2 @30107071-xy8 | 404 / 0B |
| GET /hall/api/gohal/getSysInfo2（无 query）@9299967204-xy8 | 404 / 0B，4.3s |

判据对照（kb3615 真 /hall/api Go 网关的特征）：
- 阴性对照应为 `404 / 9B / text/plain "Not Found"`，只带 `X-Env-Gateway`、**无** `X-Env-Go-Biz-Gohal-Server`；
- 头族不齐为 `200 / 125B {"err_code":41000}`；
- 真 handler 为 `200 / ~60KB + X-Env-Go-Biz-Gohal-Server: 0`。
本目标三档全部不满足，且 404 是 **0 字节 + Server: nginx** 的框架级 404，非网关 text/plain 404 ⇒ **前缀未挂载**。

## 未定性异常（不要当网关证据）

9299967204-xy8 上带 query 的 /hall/api/* 全挂死：
- `getSysInfo?os_type=2` → 000，3/3（35/40/45s 超时）
- `qaRnddd702da4?os_type=2` → 000，15s 超时

而同 vhost 无 query 的 /hall/api/* 秒回 404、`/Member/Login`（无 query）8.6s 回 200/7024B、
历史 `/Member/Login?_=`、`/Free/VCode?_=` 一直可用 ⇒ 不是"该 vhost 带 query 就挂"的通性，
只出现在 /hall/api 前缀下；30107071-xy8 上同一带 query 请求却 404 秒回。
疑似该 vhost 对 /hall/api 单独注入了参数检查并 proxy 到死上游，零响应头零正文，不构成网关存在证据。

## 复用建议

- 打同族其它 vhost 前，先发 1 发随机 action 阴性对照判前缀是否承载，别直接上 staffAllV3（否则 404/0B 与"头族不全"混淆）。
- 注意区分 `404/9B text/plain`（网关在）= 可继续，与 `404/0B + Server: nginx`（框架 404）= 前缀不存在、收口。