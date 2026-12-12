# pluto /v1 接口面 WAF 绕过：源站直连直达业务网关

## 前置条件
- 已还原目标 APP 的签名协议（本例来自 APK 逆向）：
  - data = AES-ECB 加密（key=8HvTqMh0lu9U7bXTpR1Q7mJZChQtYb1B，明文为毫秒时间戳，urlsafe-b64 输出）
  - sign = md5(data + 'dfgd5rd6g2dfgdf3r8df74vxdgse3gr7s5fsd2')
  - form 参数：timestamp / appId=17 / data / sign
- 知道 CDN 边缘挂 WAF（同路径走边缘 403），且已定位源站 IP（103.41.0.227）。

## 复现步骤
1. 源站直连（--noproxy 避免本机代理干扰，--resolve 固定源站）：
   curl -sk --noproxy '*' --resolve pluto.shurongdai.cn:443:103.41.0.227 -X POST \
     https://pluto.shurongdai.cn/v1/tourist/index/uniteProduct \
     -d 'timestamp=<ms>&appId=17&data=<AES-ECB(ms)urlsafe-b64>&sign=<md5(data+blurString)>'
   判据：HTTP 200，{"code":200,"message":"请求成功","data":[]} —— 签名协议被业务网关接受，WAF 未拦截。
2. 验证 WAF 403 只在边缘：把路径换成原 WAF 拦截路径（如 /v1/idcard/info、/v1/common/user/info、/v1/index/quota/info）同法直连：
   判据：返回业务码 JSON（如 {"code":10201,"message":"miss Authentication param"}）而非 403 拦截页 → 源站无 WAF，全部 /v1 路径可达业务网关。
3. 鉴权边界：全量 87 个 /v1 接口实测，除 /v1/tourist/index/uniteProduct（匿名，data 当前为空数组）外均要求未知鉴权参数（10201），该参数不在常见 HTTP 头、form 字段、加密 data JSON 内 —— 需抓真实客户端流量或继续逆向获取。

## 失败常见原因
- 直连也回 403 WAF 拦截页 → 源站侧也有防护，本打法不成立（本例实测未出现）。
- 10201 miss Authentication param ≠ 绕过失败，是到了业务网关但缺鉴权参数，说明 WAF 已绕过。
- 走默认解析（CDN 边缘）必然 403，必须 --resolve/--connect-to 指到源站 IP。
- 签名时间戳过期或 sign 算错 → 网关拒绝，先用 tourist 接口验证签名协议正确性。