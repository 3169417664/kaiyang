# 已证否：payTypeV4 泄漏的 sign_key 不能用来绕过 /hall 网关鉴权

## 结论
从 `/hall/api/finance/payTypeV4/*.json` 静态快照解出的 `data.sign_key`（前端支付下单签名密钥）**只用于对第三方支付通道 `/pay/wallet/*` 做商户侧签名**，不参与 `/hall` 网关的身份/签名校验。拿它自算 `sign` 打 `/hall` 不会提升权限。

## 依据（2026-11-11，8cc131.com / siteCode=2288）
前置：已解出 sign_key（见 kb id=1336），已还原前端签名算法：
```js
Lg=(e,t)=>{let n=Object.keys(e).sort((a,b)=>a.localeCompare(b)).map(k=>`${k}=${e[k]}`).join('&');return n+='&key='+t, ms.md5(n)}
```

对照实验（同一 body、同一头，唯一变量是有没有 sign）：
```
POST https://<api_domain>/hall/api/finance/pay/getPayChannel HTTP/1.1
Host: <api_domain>
siteCode: 2288
Content-Type: application/json

A) {"currency":"USDT","language":"en","platformType":"5"}
B) {"currency":"USDT","language":"en","platformType":"5","sign":"<按 Lg 用 sign_key 自算>"}
```
两边回显逐字节一致：
```
HTTP/1.1 200
content-length: 145
{"err_code":410099,"msg":"The current device has been logged out, please log in again"}
```

## 判据
- 带 sign 与不带 sign 的响应 body 长度/内容完全相同 → 服务端未把 sign 纳入该路由的校验链（既不是「sign 错」也不是「sign 对放行」）。
- 410099 是 device session 失效的统一错误码，说明拦在设备/会话层，与支付签名无关。

## 该走的方向
- sign_key 的真实攻击面在第三方支付通道 `/pay/wallet/{bppay,bobi,...}`：可离线复算/篡改充值下单载荷签名（订单金额、通道 id 等），而不是刷 /hall 的越权。
- 要打 /hall 内部路由，看 kb id=1327（BFF `/hall/api/gohal/bffApi` 用前端公开 staticToken 即可代发内部路由）这类真正缺鉴权的点。

## 常见误判
- 看到前端 bundle 里 sign 参与请求构造就以为服务端也校验 → 必须做「带/不带 / 错值」三组对照。
- 把 api_domain 网关的 410099 当成「签名不对」→ 其实是会话层拒绝，换任何 sign 都一样。