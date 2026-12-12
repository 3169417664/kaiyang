## 判据

1. 找匿名可建的 SSE 前缀：前端 bundle 里搜 `new EventSource(`，取路径；或对 `/sseApi`、`/sse`、`/api/sse` 直接 curl。
   成功特征：`HTTP 200 text/event-stream` + 初始帧 `retry:20000\ndata:连接成功`。
2. 识别单槽位语义：
   - 真实用户名 `GET .../online/{name}` → 500（如「系统繁忙」），随机名 → 200；
   - 同名并发第二次订阅会挂起/0 字节（而不是并列两条流）→ map<username, SseEmitter> 单槽位。
3. 顶替验证（关键，别只报"在线 oracle"）：
   a) `DELETE .../remove/{name}?eventType=ONLINE` → 期望 200 `{"code":200,"message":"SUCCESS"}`；
   b) 立刻 `GET .../online/{name}`，若由 500 变 200 并收到初始帧 → 已占据该用户通道；
   c) 持连观察业务帧（`event: ONLINE` + JSON 或 `event: COUNT` + 数字），需等真实消息到达，低峰期可能为空；
   d) 释放：断开订阅并再 `DELETE .../remove/{name}`，数分钟后复查该名恢复 500 即原客户端已重连。
4. 内容可控性对照（判是否可注入面板）：给 trigger 加 data/message/msg/content/payload/json、换 POST、换 eventType，若订阅端帧恒为固定文案则只构成通道顶替/DoS，不构成注入。

## 坑

- 500 不一定等于"在线"：自己的残留订阅也会占槽位，务必用随机名做基线并先 DELETE 清场；
- 单槽位顶替会让真实用户 EventSource 重连拿到 500（SSE 规范下非 200 会 fail connection），可能造成"对方页面刷新前收不到实时消息"的持久影响——测试后必须 remove 释放并复查恢复，控制干扰窗口；
- 别用浏览器直接开 SSE 做批量验证，长连接 + 浏览器上限（6 条/域）会互相排队。

## 实测

```
DELETE /sseApi/system/sse/remove/admin?eventType=ONLINE -> 200 {"code":200,"message":"SUCCESS"}
GET    /sseApi/system/sse/online/admin                  -> 200 text/event-stream (原 500)
释放后 2min：online/admin|爱丽丝|Sun|AOAO -> 500，随机名 -> 200
```