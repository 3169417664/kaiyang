## 入口
POST https://auto-insurance.money.com/kube/e2valuehandler/
Header: Content-Type: application/json（无需 Cookie/CSRF/登录）
app-version: PROD:eastus:funnelaks3useast1prod:e2ValueHandler:2.0.1（2026-11-12）

## 最小可用 body（字段须齐）
{"wizsid":"<任意随机 UUID，无需预写会话>","product":"auto","campaign":"c0019","brand":"money","mobile":0,"slideTree":"default","experienceType":"fullfunnel","industry":"insurance","localhour":12,"numOfListings":50,"requestwizardclicks":true,"fullFunnel":true,"connectionType":"Cable/DSL","tcpa":{},"transfer":{"transfer_type":"NONE"},"AttomTest":true,"e2ValueOptIn":true,"E2ValueAddressValidation":true,"contact":{"first_name":"Probe","last_name":"Testerson","email":"probe@example.org","primary_phone":"4155550199","address":"1600 Amphitheatre Pkwy","city":"Mountain View","state":"CA","zip_code":"94043","birthdate":"1985-05-05","gender":"male","own_or_rent":"own","employment_status":"employed","self_credit_rating":"good","addressVerified":true,"age":41},"driver":[{"first_name":"Probe","last_name":"Testerson","gender":"male","marital_status":"single","incident":"none","age":41,"driver_state":"CA"}],"vehicle":[{"year":"2021","make":"Toyota","model":"Camry","primary_use":"commute","annual_mileage":"12000"}],"coverage":{"has_coverage":true,"former_insurer":"Progressive","months_insured":"30","liability_limit":"100/300"}}

## 判据
- 200/1346B 且含 replacement_cost/sq_ft/stories/year_built/property.Billing=ProntoResidential ⇒ 真实外部估价已触发（x-cache:Miss、上游 0.9–1.6s）。
- 200/2B {} ⇒ 地址不在第三方住宅数据集内（商业地址如 1 Apple Park Way 亦如此），或缺地址/联系人字段。
- 400/10B {"msg":{}} ⇒ GET 同路径。
- 400/40B {"msg":"Lead is not eligible for Attom"} ⇒ 地址/一致性未过。

## 备注（复测更正）
- 每次成功请求都真实调用按次计费第三方服务；6 发间隔≥3.6s 无 429，可被匿名刷量。
- wizsid 与数据无关：换全新随机值响应仍一致（除回显 wizsid）。
- AttomTest true/false 对同一地址响应逐字节相同。
- 响应仅含房产属性 + 回显我方 contact，无用户 PII/凭据/后台；不可作为主线入口。