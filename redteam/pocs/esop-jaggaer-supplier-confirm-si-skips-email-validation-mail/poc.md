# JAGGAER ESOP 供应商门户：confirm.si 跳过邮箱校验自助建号 + 明文邮件下发初始口令

## 前置条件
- 目标是 JAGGAER ESOP 系供应商门户，路径族：`/esop/guest/*`、`/esop/toolkit/*`、`/esop/evm/*`
- 一个可收信的一次性邮箱（本例用 api.mail.tm 类服务）
- 出口需为目标所在地住宅 IP（本例西班牙 region-ES），HTTP 客户端用 `curl_cffi impersonate="chrome"`；机房/境外 IP 会被前置 Imperva 以 403/B16 短页拦掉
- 无需任何既有账号、Cookie、Token

## 完整请求链

### 1) 匿名注册入口，建立会话
```
GET /esop/guest/registration/self/supplier/view.si?userAct=changeLangIndex&language=es_ES
```
判据：`200 text/html`（数万字节，标题为门户名/Contratos 类），响应头下发 `JSESSIONID`、`VISITORID`。

### 2) 接受条款 → 进入注册表单
```
POST /esop/toolkit/registration/verifyAgreement.si
Content-Type: application/x-www-form-urlencoded

userAct=&pdfDownload=false&userAccept=accept
```
判据：`303 Location: /esop/toolkit/registration/displayRegistration.si?isOnModification=true&_ncp=<ts>-1`

### 3) 还原注册表单契约（不要手猜字段名）
```
GET /esop/toolkit/registration/displayRegistration.si?isOnModification=true&_ncp=<上一步的 _ncp>
```
表单名 `registrationBean`，字段：
`companyName, companyFiscalCode, companyCountry, companyLegalStructure, companyProvince, companyCity, companyCity2, companyAddress, companyAddress2, companyZip, companyEmail, companyPhone, companyWebSite, companyFax, companyExtCode, userSurname, userName, userEmail, userPhone, userAlias, userRole, userPrefLanguage, userTimezone, userAct`
隐藏域 `_ncp` 必须原样回带，且整个流程共用同一个 JSESSIONID。

### 4) 关键一步：直接 POST confirm.si 建号（不调用 emailValidationCode.si）
```
POST /esop/toolkit/registration/confirm.si
Referer: <步骤 3 的完整 URL>
Content-Type: application/x-www-form-urlencoded

companyName=PROVEEDOR PRUEBA SL
companyFiscalCode=<任意合法国别格式税号>
companyCity2=<城市>&companyAddress=<地址>&companyZip=<邮编>&companyCity=<城市>
companyEmail=<自控邮箱2>&companyPhone=%2B34910000000
companyWebSite=&companyAddress2=&companyFax=&companyExtCode=
userSurname=Garcia Lopez&userName=Juan
userEmail=<自控邮箱1>&userPhone=%2B34600111222
userAlias=<自定登录别名>&userAct=
companyCountry=ES&companyLegalStructure=ES00002&companyProvince=Madrid
userRole=UR00001&userPrefLanguage=es_ES&userTimezone=Europe/Madrid
```
判据：`303 Location: /esop/evm/onboarding/<新建ID>/presentation/continue.si?isOnModification=true&_ncp=...`，全程零 500。

> 注意：`emailValidationCode.si` 在该租户恒 500，但它并不是建号前置条件 —— 这是本条的核心。

### 5) 从自控邮箱取明文初始口令
收件人 `userEmail` 立刻收到：
```
from: noresponder@<portal 域>
subject: Registro en el Portal ...
正文: Bienvenido al Portal ... Se ha registrado correctamente ...
      Su Contraseña es: <REDACTED>   # 10 位纯数字明文
```

### 6) 用邮件口令登录
```
POST /esop/guest/login.do
Content-Type: application/x-www-form-urlencoded

login=<userAlias>&password=<邮件口令>&customLoginPage=/esop/guest/login.do&userAct=
```
判据：`200`，页面标题为 `Página Cambio de Contraseña`（登录态已建立，强制改密）。

### 7) 自行设定长期口令 → 进入供应商工作区
```
POST /esop/guest/login.do
Content-Type: application/x-www-form-urlencoded

password=<新口令，≥12 位混合>&confirmpwd=<同>&changePage=true&userAct=
```
判据：`303 Location: /esop/toolkit/onboarding/<ID>/view.si?_ncp=...`

新会话以 `<alias>/<新口令>` 重登 → 303 同一 view；`GET /esop/toolkit/onboarding/<ID>/view.si` → `200`，回显 `Bienvenido <姓名>` 与 onboarding 各步骤、"Resultado del Registro"。
账号可反复登录，属长期可用权限。

## 判据本质
`confirm.si` 是服务端的「建号 + 发信」入口；`emailValidationCode.si` 只是可选前置。前者不校验后者是否被调用，邮箱归属校验等于不存在。

## 常见失败原因
- **403 / B16 短页**：出口不是目标国住宅 IP，或没做浏览器 TLS/JS 指纹 → 换 region-ES 住宅出口 + `curl_cffi impersonate="chrome"`。
- **400/500 且提示 emailValidationCode 必填**：该租户已修补为真前置，需回头走验证码流程。
- **_ncp 过期或跨会话**：必须从 verifyAgreement 起在同一 JSESSIONID 内一路携带。
- **登录总失败**：登录字段是 `userAlias`，不是邮箱；邮件口令是 10 位纯数字，别混入公司电话。
- **收不到邮件**：目标发信域可能拒收部分一次性邮箱，换一家或先做 MX 可用性测试。

## 影响
- 匿名者可任意数量地自助获得可登录的供应商账号（虚构公司/税号即可）；
- 供应商工作区内的报价/合同/订单类功能对外敞开；
- 初始口令以明文邮件传输且为 10 位纯数字，可被邮箱侧或链路侧截获。

## 修复方向
`confirm.si` 服务端强制校验 `emailValidationCode.si` 已在该会话完成验证；初始口令改为一次性改密令牌（限时、单次、不可复用），不得明文邮件下发。