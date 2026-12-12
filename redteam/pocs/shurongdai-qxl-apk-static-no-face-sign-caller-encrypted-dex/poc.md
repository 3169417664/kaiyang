# qxl APK v2.19.4 客户端静态分析：face /api/v2 签名调用方不在可见代码内

## 结论（负面路线）
face.shurongdai.cn /api/v2/* 的 BrWeb 签名协议**无法从 APK 静态材料还原**：
- RN bundle（assets/index.android.bundle，2.5MB）、classes.dex strings、lib/arm64-v8a 下全部 native .so strings 全量检索：`face.shurongdai` / `api/v2` / `400101` / `BrWeb` 均 **0 命中**。
- 人脸 SDK 实为腾讯云慧眼（com.tencent.youtuface + com.webank.facelight，libYTFaceReflect / libBugly-webank / libcsgface.ocr.identify.so），其网络层无 face.shurongdai.cn 直连引用。
- → face 网关调用方藏在通付盾加密 dex（A3AEECD8.dex）或 wallet H5（w/h5/dym 的 /wallet、/Kaku 全部 403/502/维护态不可达）。

## 附带信息泄露（classes.dex 明文）
| host | 状态 |
|---|---|
| victoria.shurongdai.cn | 配 `Victoria_AESKeyPart2=7w2hOameCkR}` 分片密钥；源站与 WAF 均 502 上游死 |
| checkapp.shurongdai.cn | 175.25.57.89 |
| marketapi.shurongdai.cn | 源站 404 维护页 / WAF 403 |

wallet 维护页修复脚本托管在 `//sc.shuqudata.com/fedceshi/src/p/repair/0.1.11/index.js`（CDN 可读面）。

## 前置条件
- qxl.apk v2.19.4 解包（apktool/unzip）
- 源站直连可达：curl `--noproxy '*' --resolve face.shurongdai.cn:443:103.41.0.227`

## 复现步骤
1. 全量静态检索（判据：0 命中 = 调用方不在可见层）：
```
grep -a 'face.shurongdai\|api/v2\|400101\|BrWeb' assets/index.android.bundle classes.dex lib/arm64-v8a/*.so
strings lib/arm64-v8a/*.so | grep -E 'face\.shurongdai|api/v2'
```
2. 协议矩阵探测 face /api/v2/version（源站直连）：
```
# JSON body（任意字段组合，含 pluto 四字段 timestamp/appId=17/data/sign）
curl -sk --noproxy '*' --resolve face.shurongdai.cn:443:103.41.0.227 \
  -X POST 'https://face.shurongdai.cn/api/v2/version' \
  -H 'Content-Type: application/json' -d '{"timestamp":"...","appId":"17","data":"<pluto AES-ECB url-safe>","sign":"<md5(data+blurString)>"}'
# → 200 {"code":"400101","msg":"签名校验不通过",bizSeqNo,transactionTime}
```
判据：
- JSON body 任意字段组合（含 X-Sign/sign/signature/Authorization 头注入）→ 恒 400101，无字段名差异可枚举；
- form-urlencoded（含合法 pluto 四字段）/ XML body → HTTP 500 "Oops! Something wrong!"+traceid（Java 网关异常路径）→ 网关要求 JSON body，form 走不同解析分支，仅可作「Content-Type 必须为 JSON」的判据。
3. H5 调用方候选排查：face 根路径 403 openresty 无静态资源；h5/w/dym 的 wallet 路径全部 403/502/维护 SPA；h5.shurongdai.cn/scenesweb/src/p/knowQxl/index.html 200 可读但目录列举 403，wallet/face H5 包名盲猜全 404。

## 失败常见原因
- 试图继续在可见 dex/RN bundle/so 里找 face 签名：已穷尽，0 命中，纯浪费时间。
- 拿 pluto 协议（appId=17/AES-ECB/md5 sign）打 face 网关：恒 400101（另见条目 shurongdai-face-api-v2-origin-direct-waf-bypass-unknown-sign）。
- form/XML body 直接打：500 异常路径，不是签名错误，别误读为协议差异。

## 下一步（换维度）
1. 脱壳 A3AEECD8.dex：frida/unidbg 运行时解密（参考模拟器方案意图 #2047），拿通付盾壳内真实调用代码。
2. 从 sc.shurongdai.cn / sc.shuqudata.com CDN 枚举 wallet H5 包，找 face 前端 JS 的 sign 拼装与密钥。

## 证伪条件
若脱壳 A3AEECD8.dex 或 H5 wallet 包内找到 face 签名算法（非 pluto 协议）并实测换得非 400101 响应，则「客户端材料拿不到」结论作废。