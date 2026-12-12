# basekx q/kline limit 超 @Max 回显未本地化 Spring 校验消息 key

## 1) 正常基线
GET /futures/fapi/market/v1/public/q/kline?symbol=btc_usdt&interval=1m&limit=1000 HTTP/1.1
Host: www.basekx.com

→ 200，120268B
{"code":0,"msg":"success","data":[{...}]}

## 2) 触发（仅改 limit）
GET /futures/fapi/market/v1/public/q/kline?symbol=btc_usdt&interval=1m&limit=2000 HTTP/1.1
Host: www.basekx.com

→ 200，74B
{"code":-1,"msg":"{javax.validation.constraints.Max.message}","data":null}

limit=2001 / 5000 / 10001 / 2147483647 → 同一 74B 响应（稳定可复现）

## 3) 对照
limit=abc / 1' / -1 → {"code":-1,"msg":"invalid param"} 或 "invalid limit"
说明只有超过 @Max 上限时才走“未本地化消息 key”这条路径，不是随机错误。

## 判据
- 只有超上限才回显 `{javax.validation.constraints.Max.message}`，且多次稳定
- 说明 Spring Bean Validation 的 MessageSource/i18n 未配置，内部 key 直接外泄
- 无堆栈、无类名、无配置值 —— 影响限于 Spring 指纹与校验实现细节

## 失败时的常见原因
- 返回普通 "invalid param"：参数未进入 Bean Validation 层（可能被网关先拦）
- 400 + HTML：边缘/WAF 拦截，不是应用层响应
- 需要账号/签名：该入口不是公开行情面