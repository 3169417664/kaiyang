## 结论
`POST https://saas-api.incodesmile.com/0/omni/add/face?captureType=AUTO&imageType=selfie` 只吃两种载体：
1. `Content-Type: application/json`，body `{"base64Image":"<base64，无 data: 前缀>","encrypted":true,"faceCoordinates":...,"clientInfo":{"deviceClass":"desktop"},"metadata":{}}` —— base64Image 必须是官方 WASM 加密后的串（客户端 `MlWasmApi.ens()`）；
2. `{"imageUrl":"https://<INCODE 白名单域>/x.jpg"}` —— 非白名单域直接 400 `Invalid image URL, it must belong to a whitelisted domain`。

裸 `image/jpeg` / `application/octet-stream` 一律 **415 Unsupported Media Type**；`{"image":...}` 400 `base64Image or an image URL must be provided`；`{"base64Image":...}` 未加密 → 400 `Invalid argument`；加 `encrypted:false` → 406。

## 取证来源
npm `@incodetech/welcome@1.95.0` 的 `dist/onBoarding.mjs` 中 `uploadSelfie()`：header 走 axios 默认 JSON，body 见上，image 先经 `MlWasmApi.ens()`。

## 下一步（已完成）
用 Node/Playwright 加载 SDK 的 WASM 完成 `ens()` 后提交；或把自拍托管到白名单域（INCODE 自有 CDN / 已接入租户的域名）。HTTP 头：`X-Incode-Hardware-Id: <ACCESS JWT>`、`api-version: 1.0`。

2026-11-11 已按此契约打通：无头 Chrome 加载 webLib.wasm → `new UtilityApi().ens(faceB64)` → 同一 JSON body 提交，200 且回 `{"confidence":1.0,"age":33,"hasFaceMask":true,"sessionStatus":"Alive"}`（服务端真解密打分）。完整链路（含 interview token、坐标项、对照）见 `incode-omni-add-face-ens-authenticated-facewrite-200-real-score`。