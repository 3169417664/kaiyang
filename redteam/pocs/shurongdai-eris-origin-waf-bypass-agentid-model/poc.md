# 源站直连绕 WAF + agentId 渠道鉴权模型还原（eris/earth API 群）

## 前置条件
- 本机能直连源站 `103.41.0.227:443`（绕过记录代理与前置拦截节点 120.133.61.170）。
- 请求必须走源站 IP 直连 + `Host: eris.shurongdai.cn`（或 earth 域），否则 TLS 握手被拦或返回 403 拦截页。
- POST 请求体必须为 JSON（`Content-Type: application/json`）；form-encoded 一律 405。

## 网络路径判据（WAF 绕过验证）
| 路径 | 现象 |
|---|---|
| 经记录代理访问 eris 域 | TLS 握手被拦（error:0A000126 SSL unexpected eof） |
| 直连 120.133.61.170 + Host | HTTP 403 拦截页 |
| 直连 103.41.0.227 + Host: eris.shurongdai.cn | HTTP 405（Allow: POST），Server: BrWeb，CORS 暴露 `Access-Control-Expose-Headers: agentId, uid, token` |

判定成立：源站直连可达后端 BrWeb，WAF/拦截层被网络层绕过。

## agentId 鉴权模型（渠道开关 + 枚举 oracle）
POST `{源站}/h5/v1/landing/login`，Host: eris.shurongdai.cn，JSON body `{}`：

| agentId 头 | 响应码 | 含义 |
|---|---|---|
| （缺省） | 10106「登录错误，请退出重试」 | 无 agentId 被统一拦截层挡住 |
| 1000 | 10002「请退出重试，或联系客服」 | 渠道有效、过渠道校验层（当前唯一在架渠道） |
| 1 / 100 / 999 / 10000 / 100000 / 17 | 10019「渠道已下线，请联系客服」 | 渠道无效/下线 |

- agentId 头即鉴权开关；CORS 把 agentId+uid+token 三元组暴露为鉴权头组合。
- 10106/10019/10002 三种响应构成渠道枚举 oracle，可用于扫渠道号（1000 为实测唯一有效）。

## earth 域鉴权模型
- `GET {earth}/earth/app/get/version` → `{"code":0,"message":"成功","data":"2.19.4","success":true}`，完全无鉴权。
- `POST {earth}/earth/sms/send`（agentId: 1000，body {"mobile":"13800138000"}）→ `{"message":"permission_session timeout.","code":10105}`：短信接口有独立 permission_session 会话鉴权层，Cookie/Header/Body 三位置传值均同响应；会话获取机制未定位（需 APK 逆向）。

## 接口清单（landing 前端 chunk 静态逆向交叉验证）
- POST `{eris}h5/v1/login/captcha/apply`（短信验证码申请，未实测）
- POST `{eris}h5/v1/landing/check/register`
- POST `{eris}h5/v1/landing/login`
- POST `{eris}h5/v1/landing/get/theme`
- GET  `{earth}app/get/version`

## 复现请求示例
```
POST /h5/v1/landing/login HTTP/1.1
Host: eris.shurongdai.cn
Content-Type: application/json
agentId: 1000

{}
```
直连命令形态：`curl --noproxy '*' -k https://103.41.0.227/h5/v1/landing/login -H 'Host: eris.shurongdai.cn' -H 'Content-Type: application/json' -H 'agentId: 1000' -d '{}'`

## 失败常见原因
1. 没走源站 IP 直连（域名解析到的节点带拦截层）→ 403/TLS eof。
2. POST 用了 form-encoded → 405（必须 JSON）。
3. 缺 agentId 头 → 10106 统一拦截。
4. earth 短信接口拿 10105 → permission_session 会话层，普通传参过不去，需 APK 逆向找会话获取。
5. 渠道号猜错 → 10019 渠道已下线。