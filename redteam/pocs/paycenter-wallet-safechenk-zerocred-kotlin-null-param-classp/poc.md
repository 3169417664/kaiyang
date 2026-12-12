# paycenter-wallet safeCheck 零凭据触达业务层 + Kotlin 非空参数异常回吐内部类路径

适用：paycenter-wallet 微服务（APISIX 前置），路径 `/wallet/v2/noWalletBubble/*`。
响应头会带 `x-env-apisix: 0`、`x-env-paycenter-wallet: 0`，同族链路还会带 `x-env-go-biz-finance-center-openapi: 0`。

## 前置条件
- **无需账号、无需签名**：token 头必须**整字段删除**（不填空值、不填随机值 —— 空值/伪值可能被网关提前拦截）。
- 完整头族（缺一即可能被网关吞掉）：`siteCode`、`domain`、`platformType: 5`、`x-version`、
  `Content-Type: application/json;charset=UTF-8`、`x-data-mode: plain` + 完整设备头。
- 直连：`curl --noproxy '*'`。

## 请求
```
POST /wallet/v2/noWalletBubble/safeCheck HTTP/2
Host: <api_host>
siteCode: <n>
domain: <主站 host:port>
platformType: 5
x-version: v7.6.7
Content-Type: application/json;charset=UTF-8
x-data-mode: plain

{}
```

## 判据
```
HTTP 200 / 165B
x-env-apisix: 0
x-env-paycenter-wallet: 0
x-env-go-biz-finance-center-openapi: 0

{"code":1,"msg":"Parameter specified as non-null is null: method com.universe.base.common.res.ResResult$Companion.failed, parameter msg","data":null,"success":false}
```
要点：`msg` 出现 Kotlin 运行时原文 `Parameter specified as non-null is null: method <内部全限定类名>.failed`
⇒ 请求已穿过网关鉴权层、进入服务端业务方法体。

## 两级阴性对照（缺一不可）
| 对照 | 请求 | 期望 | 证明 |
|---|---|---|---|
| A | `POST /wallet/v2/noWalletBubble/qaRnd<rand>` | 404 + Spring 原生 JSON（~113B，path 含完整路径）| 前缀真实挂载、safeCheck 真 handler |
| B | `POST /wallet/v2/zzqNoPrefix<rand>` | APISIX 原生 `404 Route Not Found` | `/wallet/v2` 是通配转发，业务 404 与网关 404 必须按体区分 |

## 实例
- siteCode 1382：https://140.150.9.179（原条目）
- siteCode 1522：https://b237jdre1r.apeir820hd465.xyz（本轮新增，主站 `xn--4kqa8276ca.xn--oyr82nirffst.ivuys.cn`）

## 影响边界（不要过度定级）
- 仅泄露内部实现类/方法名（`com.universe.base.common.res.ResResult$Companion.failed`）与参数名 `msg`。
- 未泄露堆栈帧、版本号、SQL、文件路径或任何凭据；无业务数据返回；无写操作。定 **low**。
- 不要叙述成「非预期访问业务数据」—— 它只是零凭据可达业务层 + 未处理异常信息泄露。

## 常见失败原因
1. token 头保留但为空/随机 → 网关 401 / 业务错误（假阴性）；
2. 缺任一设备头/业务头 → 路由或解密失败；
3. 漏 `noWalletBubble` 段 → 404 非 Spring 错误体，误判「接口不存在」；
4. 走代理 → 000 / TLS EOF / 响应被改写。