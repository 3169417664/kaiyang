# transferCertificate 无服务端同步抓取（SSRF 阴收口）

## 结论
`POST /hall/api/finance/pay/transferConfirm` 的 V1 六键体里 `transferCertificate` 只是被当字符串收下：
- 同步路径上**没有**对它的 URL 抓取（不可路由地址也不会把耗时推高）；
- 也**没有**可达性校验（不可路由 URL 同样 code:1「返回成功」，不报错）。

**不要**再把这个参数当 SSRF 入口去打内网/1Panel。

## 复现（2 发对照，前提：一个能建单的活动会员会话）
```text
# 1) 建单（money 恒 '10'，零支付）
POST /hall/api/finance/pay/offlineOrderV3
body(明文): {"paymentid":22,"receive_id":30044,"money":"10","payCurrency":"USDT","mergeStatus":0,
             "pnt":"NORMAL","name":"","payAddress":"","memberReduceMode":0,"payEntryId":0,
             "activeConfig":{"activeConfig":false,"discountCouponId":""}}
→ 200/2200B code:1, data.order_no=<ORDER>, status=1「等待支付」

# 2A) 不可路由凭证
POST /hall/api/finance/pay/transferConfirm
body: {"order_no":"<ORDER>","transferCertificate":"http://10.255.255.1/probe.png",
       "name":"","utrCode":"","payRemark":"","userRemark":""}
→ 200/88B/0.538s {"code":1,"msg":"返回成功","data":{}}

# 2B) 真实可取桶直链（对照）
body: {"order_no":"<ORDER_B>","transferCertificate":"https://<bucket>-1565-ppp.oss-accelerate.aliyuncs.com/pay/<key>.png", ...}
→ 200/88B/0.351s {"code":1,"msg":"返回成功","data":{}}
```
判据：耗时比 0.538/0.351 = **1.53×**（远低于 ≥3×），且状态码/长度/code/msg 逐字同形 ⇒ 同步抓取不存在。

## 未排除的形态（下一轮若要闭合）
- 异步后台队列抓取（同步响应看不出）→ 需 OOB 回连（自有可控 HTTP 监听）或回读两单 orderInfoV2 看是否有抓取失败标记。
- `10.255.255.1` 在云内网可能立即回 ICMP unreachable（毫秒级），延迟判据灵敏度有限；但「不可达 URL 也 code:1」这一条独立说明抓取失败不参与业务判定。

## 相关（别混淆）
- 上传面 `certify/uploadpay` 对非图片内容有真门：`filename=probe.html` + `Content-Type: text/html` + 278B ASCII 标记 → `200/74B {"errorCode":41050,"msg":"您上传的格式/大小不符合,请重新上传"}` + `X-Env-Go-Biz-Finance-Center:0`（与 kb#608 六实例一致：内容嗅探 + 图片扩展白名单真实生效）。74B 属「内容不合规」档，86~94B 才是字段名/载体错档。
- 该门只拦「内容不是图片」，不拦「伪造凭证」：合法 PNG 仍可 code:1 写 `pay/` 并得公有直链（kb#608 / fact#107425），伪造凭证链不受影响。