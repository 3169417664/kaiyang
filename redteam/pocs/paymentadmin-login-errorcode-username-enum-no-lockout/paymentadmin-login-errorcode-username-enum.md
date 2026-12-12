# 支付管理后台 /paymentadmin/login 错误码差分用户名枚举 + 无失败锁定

## 0. 结论一句话
`POST /paymentadmin/login` 在口令错误时按"用户名是否存在"返回不同业务码
（`-3`=用户名不存在，`-4`=密码错误），HTTP 恒 200、无验证码、无失败锁定，
因此是一个免费的账号存在性 oracle，并可直接作为定向弱口令的前置。

## 1. 前置条件
- 能访问 `https://<HOST>/paymentadmin/`（匿名，无需 Cookie/Token）
- 请求头必须是 `Content-Type: application/json`，body 为 JSON
- 执行机若设了系统代理，加 `curl --noproxy '*'`，否则可能拿到代理页/ TLS 中断

## 2. 请求与响应

### 2.1 基线：不存在的用户名 → -3
```http
POST /paymentadmin/login HTTP/2
Host: <HOST>
Content-Type: application/json
User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36

{"userName":"nosuchuser_zz9","password":"x"}
```
```json
HTTP/2 200
{"status":0,"msg":"","data":{"authToken":"","errorCode":-3,"message":"","success":false}}
```

### 2.2 存在的用户名 + 错口令 → -4
```http
POST /paymentadmin/login HTTP/2
Host: <HOST>
Content-Type: application/json

{"userName":"blhxadmin","password":"x"}
```
```json
HTTP/2 200
{"status":0,"data":{"authToken":"","errorCode":-4,"success":false}}
```
`shouyinyuan` 同样返回 `-4`，连续两次一致。

### 2.3 码表来源（前端）
`/paymentadmin/` 下 `js_app.js` 里对 `errorCode` 做文案映射：
- `-3` → "用户名不存在"
- `-4` → "密码错误"
与后端返回完全一致 ⇒ 不是偶发差异，是设计上的码值区分（CWE-204）。

## 3. 判据
| 现象 | 含义 |
|---|---|
| `data.errorCode == -3` | 账号不存在 |
| `data.errorCode == -4` | 账号存在、口令错 → **命中** |
| `data.success == true` 且 `data.authToken` 非空 | 登录成功，拿到后台会话 |
| 表单编码 / 非 JSON 请求 | 落到别的分支，返回形态不同，不能当 oracle |

只看 HTTP 状态码没有意义，全程 200。

## 4. 无锁定 / 无验证码的验证方式
1. 同一用户名连续错口令 ≥10 次（实测 26 次 + 2 次），观察：
   - 是否出现验证码字段/图片；
   - 是否出现 4xx、429、`-5`（等待确认）、账号锁定文案；
   - 响应时延是否阶梯上升。
2. 实测：26 次 + 2 次全部 `-4`，无验证码、无 429、无锁定、时延稳定 0.6–1s ⇒ 可无限次尝试。
3. 这一步是"能不能继续爆破"的判据，别只打一次就下结论。

## 5. 枚举与后续
- 候选：`admin`、`administrator`、`<品牌>admin`、`shouyinyuan`（收银员）、`caiwu`/`finance`、`yunying`/`operation`、`kefu`、`test`。
- 命中 `-4` 的账号进入定向弱口令（品牌名+年份、`Admin@123`、`123456`、默认初始口令）。
- 控速 1–2 req/s，避免触发网关层限速或运营告警；即使应用层无锁定，前置 WAF 仍可能有 IP 频控。
- 拿到 `authToken` 后再谈出款/代付面，枚举本身不构成登录。

## 6. 与本靶其它条目的关系
同一目标同一后台还有 `GET /paymentadmin/file/get` 未鉴权 + Java 堆栈回显
（KB code: `paymentadmin-file-get-unauth-spring-stacktrace-leak-upload-w`），
两者共享同一套 `com.bosmatic.web.base` 服务端与 `SecurityFilter` 白名单认知，
可配合使用：栈回显给出类/行号，本条给出账号面。

## 7. 本靶实测值（2026-11-12）
- 入口：`https://blhx-bj.net/paymentadmin/login`
- 枚举命中账号：`shouyinyuan`、`blhxadmin`（均为 `-4`）
- 尝试量：两账号合计 28 次错口令，零锁定；整体约 120 次请求，0.6–1s/次
- 未取得任何账号口令，未进入后台，未触达出款链路
