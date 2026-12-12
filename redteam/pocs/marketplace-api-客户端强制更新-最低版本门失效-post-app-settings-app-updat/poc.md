# 强制更新 / 最低版本门完全失效（app-update 恒 updateAvailable=false）

## 结论
`POST /app/api/v1/app/settings/app-update` 服务端**不存在任何版本比较逻辑**：对任意 `currentVersion`（含极端旧版 0.0.0 与极端新版 999、负数 -1）一律返回 `{"updateAvailable":false}`，响应契约里也**没有** `latestVersion` / `downloadUrl` / `minSupportedVersion` 字段。后果是旧版客户端永远不会被引导升级，安全修复无法通过更新通道下发；同时该端点不能用来投递恶意更新（无下载地址、无重定向）。

## 前置
- 一枚能过网关的 `X-API-Key`（App 内置常量，取法见客户端内存/流量收割）；
- 任意有效账号的 `Authorization: Bearer <JWT>`（邮箱 OTP 自助注册即可，零成本）；
- 源站 IP 已知时用 `--resolve` 直连绕 CF 边缘；全程 `curl --noproxy '*'`（走本机代理会得到 403/代理页 = 最常见假阴性）；
- 包间 ≥0.55s，串行，只读 POST，无副作用。

## 步骤 0：确认端点方法与鉴权前置（排除"打错端点"）
```bash
BASE=https://<API_HOST>/app/api/v1
KEY='<X-API-Key>'; AT='<access token>'
curl -sS --noproxy '*' -o /dev/null -w 'GET  %{http_code} %{size_download}\n' \
  -H "X-API-Key: $KEY" -H "Authorization: Bearer $AT" "$BASE/app/settings/app-update"
# 期望 405 / ~199B {"reason":"METHOD_NOT_ALLOWED"} → 该端点仅 POST

curl -sS --noproxy '*' -o /dev/null -w 'KEYONLY %{http_code} %{size_download}\n' \
  -H "X-API-Key: $KEY" "$BASE/app/settings/app-update"
# 期望 401 / ~174B "Access token is required" → 需要 key + Bearer 双前置（非匿名可滥用）
```

## 步骤 1：参数校验收敛证明（证明 200 是业务返回而不是字段没传到）
```bash
post() { curl -sS --noproxy '*' -H "X-API-Key: $KEY" -H "Authorization: Bearer $AT" \
  -H 'Content-Type: application/json' -X POST "$BASE/app/settings/app-update" \
  --data-binary "$1" -w '\n[%{http_code} %{size_download}]\n'; }

post '{"appId":"ONEPLACE_MARKETPLACE","platform":"ANDROID","currentVersion":"1.3.0"}'      # 200/189
post '{"appId":"ONEPLACE_MARKETPLACE","platform":"ANDROID","currentVersion":""}'           # 400 "Current version is required"
post '{"appId":"FOO","platform":"ANDROID","currentVersion":"1.3.0"}'                        # 400 "Invalid application ID"
post '{"appId":"ONEPLACE_MARKETPLACE","platform":"android","currentVersion":"1.3.0"}'      # 400（枚举大小写敏感）
post '{"appId":"ONEPLACE_MARKETPLACE","platform":"ANDROID","currentVersion":"1.3.0 (6)"}'  # 422 UNPROCESSABLE
```
判据：四种非法输入分别落到 400/422 的不同文案 ⇒ 参数层逐项校验真实生效，合法请求的 200 是真正的业务返回值。

## 步骤 2：版本扫描（核心判据）
```bash
for v in 0.0.0 0.0.1 1.0 1.2.9 1.3.0 6 999 -1; do
  post "{\"appId\":\"ONEPLACE_MARKETPLACE\",\"platform\":\"ANDROID\",\"currentVersion\":\"$v\"}"
done
for v in 0.0.0 0.0.1 1.2.9 1.3.0 999; do
  post "{\"appId\":\"ONEPLACE_MARKETPLACE\",\"platform\":\"IOS\",\"currentVersion\":\"$v\"}"
done
```
本例结果：全部 **HTTP 200 / 189B**，`data` 恒为 `{"updateAvailable":false}`；去掉 `timestamp` 字段后 20 个样本 md5 完全一致（逐字节同构）。

判定成立的关键差分（缺一不可）：
1. 极端**旧**版本（0.0.0、0.0.1）不触发更新；
2. 极端**新**版本（999、9.9.9、-1）也不触发更新 → 说明不是"版本判断逻辑写错"，而是**恒 false 的硬编码/空实现**；
3. 两个平台（ANDROID / IOS）表现一致；
4. 响应体不存在 `latestVersion` / `downloadUrl` / `minSupportedVersion` 任何字段 → 无法推断应有版本，也无法用于更新投递。

## 步骤 3（可选）：客户端制品侧交叉验证
若手上有多版 APK/XAPK，可静态比对路由集合，判断"换客户端版本"能否绕过别的限制：
```bash
unzip -j app.apk 'lib/arm64-v8a/libapp.so' -d out/
strings -n 6 out/libapp.so | grep '^/v1/' | sort -u > routes_130.txt
# 与旧版求交差，检查新增路由中是否存在 checkout/create-order/发卡类写接口
```
本例 1.1.0/1.2.0/1.3.0 三版路由数 57/61/62，新增仅 4 条（含 1 条 GET 读接口），无新增下单/发卡入口，四类头常量逐字节未变 ⇒「靠旧版客户端绕过更新门」这一假设被证否。

## 判据汇总
- 成立：合法请求 200 且 `updateAvailable=false`；0.0.0 与 999 **都** false；响应无版本号/下载地址字段。
- 不成立（立即停止）：任一 `currentVersion` 返回 `true`；响应出现 `latestVersion`/`downloadUrl`；GET 返回 200（说明端点语义变了，需重新理解）。
- 定级：low。危害是"防御能力缺失"（安全补丁无法强制下发），不是直接数据获取；且无 downloadUrl ⇒ 不构成更新劫持，也不构成任意文件下载。

## 失败时的常见原因
1. **只带 X-API-Key 不带 Bearer** → 401/174B，会被误当成端点不存在；必须双前置。
2. **`platform` 写成小写** → 400（枚举大小写敏感），会被误判为"参数没生效"。
3. **`currentVersion` 带后缀**（如 `1.3.0 (6)`、`v1.3.0`）→ 422/153B，说明服务端对格式有强约束；先传纯 `x.y.z` 建立基线。
4. **走代理** → 403/代理页/000；一律 `--noproxy '*'`，必要时 `--resolve` 钉源站。
5. **把 405 当 404**：GET 返回的是 `METHOD_NOT_ALLOWED` 而非路由不存在，别据此判断"端点已下线"。
6. **用不存在的 appId 猜产品**：非法枚举直接 400，先从客户端常量或 swagger 里取真实 appId。