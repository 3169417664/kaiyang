## 判据
- 统计/埋点端点（tracker.js 配套的 /track.php、/collect、/analytics 类）：字段只认 JSON body、免认证、POST 即插库。
- 生产 display_errors=On + PDO ERRMODE_EXCEPTION + MySQL 严格模式 → 任何字段超长/类型不符都把**列名原文**回给客户端。
- SQL 注入即使全 prepared 绑定（已证伪注入），该预言机仍然成立——报错来自 DB 层约束，与语句拼接无关。

## 探针模式（1 请求换 1 个列名）
- 字符串列：把字段值放大到 300~600 字符 → 500 `{"error":"SQLSTATE[22001]: ... 1406 Data too long for column '<列名>' at row 1"}`
- 整型列：填 20 位大整数 → 500 `SQLSTATE[22003] 1264 Out of range value for column '<列名>'`
- 容量二分：500 通过/1000 报错 → 容量∈[500,1000)，依次收窄。
- 字段通过了超大值（如 70000 字符仍 200）→ 该列 LONGTEXT 或字段未绑定，存储不证死。

## 实测样本（go-baijia.com.cn /track.php，2026-11-03）
- vid×300 → `Data too long for column 'visitor_id'`；sw=99999999999999999999 → `Out of range value for column 'screen_w'`
- 一轮 20 请求（3.5s 间隔防限流）枚举出三表全部列名，并测绘 url/referrer ≥500 字符可存（= 存储型 XSS payload 容量图）。

## 产出与后续
- 完整 schema 图（列名+类型+容量）→ 判断哪些字段进后台统计面板渲染 → 存储型 XSS 的落点与 payload 长度上限。
- 边界：异常仅携元数据无数据值读回；无 duplicate-entry 携值错误时不存在数据存在性预言机。

## 坑
- 高速站点有统一限流伪响应（如 200/大体积限流页），间隔必须压到阈值之下（本例 ≥3s），判真以响应体差异为准。
- 未知 action 别乱猜：先扒 tracker.js 源码拿 action 全集与字段结构（本例 pv/eng/ev/hm 四个，22 词字典枚举全是 Unknown action）。