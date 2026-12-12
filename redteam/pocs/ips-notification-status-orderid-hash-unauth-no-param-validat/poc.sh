# IPS 支付回调：无认证 + path 参数零校验 + 内部类名泄露

## 前置
- 支付网关暴露 IPS 通道：`/ips/notification/{status}/{orderId}/{hash}`
- `/v3/api-docs.yaml` 中三个 path 参数均为自由 `string`，无 pattern / format / minLength / example；handler（ips-controller.notification*）映射 GET/HEAD/POST/PUT/PATCH/DELETE/OPTIONS 全部方法
- 无需账号 / 会话 / Authorization
- CDN 前置时 `--resolve <PAYMENT_HOST>:443:<SOURCE_IP>` + `--noproxy '*'` 直连源站（经 CDN 会按出口 IP 概率 403 / 大体积拦截页）
- **全程只使用不存在的订单号**，不触发资金状态变更

## 1) 基线：匿名进入业务逻辑
```bash
curl -sk --noproxy '*' --resolve <PAYMENT_HOST>:443:<SOURCE_IP> -i \
  'https://<PAYMENT_HOST>/ips/notification/SUCCESS/PROBE-NONEXIST-<rand>/4b7eb4f3516f9a6eda933b9c5514c8b2'
```
判据：`HTTP/1.1 302`，`Location: https://<WWW_HOST>/notify/fail`，0B，无 401/403。

## 2) hash 段无格式/长度/解码校验
```bash
curl -sk --noproxy '*' --resolve <PAYMENT_HOST>:443:<SOURCE_IP> -i \
  'https://<PAYMENT_HOST>/ips/notification/SUCCESS/PROBE-NONEXIST-<rand>/!!!nothing-like-a-hash%3F%3F%3F'
```
判据：与随机 hex hash **逐项相同**的 302（同 Location、0B）。

## 3) status 枚举解析先于一切校验，且异常页泄露内部包名+类名
```bash
curl -sk --noproxy '*' --resolve <PAYMENT_HOST>:443:<SOURCE_IP> -i \
  'https://<PAYMENT_HOST>/ips/notification/NONEXIST/PROBE-NONEXIST-<rand>/<random32hex>'
```
判据：
```json
{"exception":"java.lang.IllegalArgumentException",
 "message":"No enum constant com.<corp>.payment.ips.dto.IPSNotificationStatus.NONEXIST",
 "path":"/ips/notification/NONEXIST/..."}
```
枚举取值只有 SUCCESS / FAIL；PENDING、DECLINED、REJECTED、CANCEL、CANCELLED、OK、小写 success、带空格 → 全部返回同一 `No enum constant` 500。

## 4) 缺 hash 段 → 静态资源兜底（无独立参数校验层）
```bash
curl -sk 'https://<PAYMENT_HOST>/ips/notification/SUCCESS/PROBE-NONEXIST-<rand>'
```
判据：`404` + `NoResourceFoundException`，message 为 `No static resource ips/notification/...` —— 少一段就直接落到 Spring 静态资源处理。

## 5) orderId 无格式/长度校验
`abc` / UUID / 300 字符 → 全部 302；`POST` 空体 → 同为 302。

## 判定边界
- 成立：无认证层（无 401/403）、三个 path 参数零格式校验、异常页回显内部包名+类名、handler 把 7 种 HTTP 方法全部映射。
- 未证：该端点是否另有 hash 等值校验 —— 需**真实订单 + 错误 hash** 才能产生分叉，本次只用不存在订单，不下这个结论；也不要拿真实订单去验证资金状态。
- 别把 `302 → /notify/fail` 读成"回调被拒"：这是业务层对不存在订单的固定跳转，恰好证明请求已被处理。

## 失败常见原因
- 403 / 5KB 级拦截页：CDN 按出口 IP 概率拦截，换源站 IP 直连或换出口重试。
- 404 且 `No static resource`：路径段不全（必须三段）。
- 500 但不是 `No enum constant`：该实例 status 解析实现不同，仍可用"无认证层 + 固定 302 行为"两条下结论。