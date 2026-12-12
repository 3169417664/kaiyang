## 环境
- api.bitunixvip.com / .net（同 C 段，nginx/1.30.1 + Aliyun WAF + Envoy）
- 出口：HTTPS 转发代理 https://208.115.248.187:443（verify=False、trust_env=False），逐发 ≥8s

## 实测
| 请求 | 结果 |
|---|---|
| /welfare/api/public/v1/reslot/get?slotCode=SLOT_HOME_CAROUSEL_BANNER | 200/1954B, application/json, x-envoy-upstream-service-time:11（正控） |
| /atxr<8hex>（顶层随机段） | 403/2710B, text/html「Access restricted」（负控，WAF） |
| /gateway/、/gateway/<rand>、?trace=true、/error、/health、/routes、/metrics、/version、/status、/ping、/actuator | 404 / 62B / text/plain / sha16=26aca301ede6a3cf，无 x-envoy-upstream-service-time |
| /gateway/welfare/api/public/v1/reslot/get?slotCode=... | 同上 62B（不剥前缀、不转发） |
| /gateway/actuator/health、/info、/gateway/routes | 403/2710B WAF |
| /gateway/%61ctuator/health、actuator;/health、//actuator/health、./actuator/health、ACTUATOR/health、actuator%2Fhealth | 全 403/2710B WAF |

响应体（62B，2 空格缩进）：
```
{
  "code": 404,
  "data": {
    "message": "Not Found!"
  }
}
```

## 判据
- 非 SCG/WebFlux：无 timestamp/path/status/error/trace/checkpoint，无 _links 或 vnd.spring-boot.actuator；?trace=true 无变化；Accept: text/html 与 */* 响应逐字节相同（Spring 会内容协商）；CT=text/plain 而非 application/json。
- 无上游：与同批正控/WAF 页不同，62B 响应缺 x-envoy-upstream-service-time，且 18 条不同子路径（含本应剥前缀命中 CMS 的 /gateway/welfare/...）全部同一 sha16。
- actuator 面：被 WAF 规则挡（非端点不存在），任何编码/位置变体都 403/2710B。