## 结论
认证态普通用户一键拉取本人**完整 PII + 资金明细**，服务端无二次确认、无水印、无脱敏：
- `GET /api/v2/data-export?categoryId=3&dateFrom=..&dateTill=..` → 200 JSON，`data.blob` 内联 `data:application/pdf;base64,...`
  PDF 正文逐字含：User Id、注册 IP、姓名、生日、邮箱、电话、性别、国家、邮编、城市、币种余额、
  Payments 交易明细表（User ID / Time / Transaction ID / Amount / Type / Status / Payment type / Payment PSP / Currency）
  页脚 "VALID WITHOUT SIGNATURE"
- `GET /api/v2/user-last-month-report` → 200 流式 last_month_report.xlsx（~5953B）
- `GET /api/v2/user-annual-report?reportYear=2025` → 200 流式 resumen_anual.xlsx（~5852B）
- 导出类目表 `GET /api/v2/data-export/categories` → id 1..6 = limits / sessions / payments / bets(sport) / bets(casino) / bonuses

## 前置条件
- 一个普通用户会话（Authorization: Bearer <JWT> + Cookie: sid=...）
- 注册流程本身可自动化（/api/v2/altcha/challenge PoW + /api/v2/registration），故该 PII 导出面可被批量触达

## 复现步骤
1) 类目清单（同时当会话有效性对照）
   `GET /api/v2/data-export/categories`（Bearer + sid）→ 200 / 653B，data=[{id:1,title:limits},{2:sessions},{3:payments},{4:bets(sport)},{5:bets(casino)},{6:bonuses}]；匿名 → 274B apiErrorCode:32
2) 取导出物
   `GET /api/v2/data-export?categoryId=3&dateFrom=2026-10-01&dateTill=2026-11-08`
   → 200 / ~19.6KB JSON {"status":"ok","code":200,"data":{"filename":"data_export_<ts>.pdf","blob":"data:application/pdf;base64,JVBERi0x..."}}
3) 落盘 + 提字
   `python3 -c "import json,base64; d=json.load(open('r.json'))['data']; open('export.pdf','wb').write(base64.b64decode(d['blob'].split(',',1)[1]))"`
   再用任意 PDF 文本提取（zlib 解压 stream + 抓 Tj 操作符）读出 PII 全文
4) 月报/年报
   `GET /api/v2/user-last-month-report` → 200 / application/vnd.openxmlformats-officedocument.spreadsheetml.sheet / filename="last_month_report.xlsx" / PK 头流式
   `GET /api/v2/user-annual-report?reportYear=2025` → 200 / filename="resumen_anual.xlsx"

## 判据 / 假阳性排除（必做）
- **跨用户对照**：用 B 会话重复同一端点，PDF 内 User Id 与 Email 必须恒等于 B 的身份（逐字段与 A 不同）
  ⇒ 证明内容由服务端按会话生成，不是缓存/共享产物
- 匿名请求返回 apiErrorCode:32（而非同一 PDF）⇒ 端口确实要求认证，不属未授权面，属"认证态数据最小化/导出治理缺失"

## 影响面
任何已登录用户可一键拉取本人全部业务数据（PII + 资金流水）。注册免人工 → 可批量自动化触达。
属于数据导出治理缺陷（缺少二次确认/水印/脱敏/导出限额），非越权读取他人数据。

## 失败/误判常见原因
- 只看到 JSON 就以为没泄漏：blob 是内联 base64 PDF，必须解码提字
- 拿同一会话重复拉两次就断言"内容按会话生成"：不够，必须跨两个不同 uid 的会话对照
- 月报/年报是附件流而非 JSON，容易因 Content-Disposition 被忽略
- curl 未加 --noproxy '*' 会被本机代理干扰，导致误判为 403/超时