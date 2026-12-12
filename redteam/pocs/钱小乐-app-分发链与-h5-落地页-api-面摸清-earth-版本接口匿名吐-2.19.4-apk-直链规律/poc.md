# 钱小乐 APP 分发链与 H5 落地页 API 面摸清（APK 直链 + earth/eris 接口群）

## 结论
官网二维码 → 落地页(React SPA) → APK 分发链完整还原：
- 版本接口 `https://earth.shurongdai.cn/earth/app/get/version` 非预期匿名可访问，返回 APP 当前版本 2.19.4
- APK 直链规律：`https://download.shurongdai.cn/qxl_v<version>_<apkName>.apk`
  - `<version>` 来自 earth 版本接口
  - `<apkName>` 由落地页渠道参数 `c=cj_qxlgw_main1 → gwmain1` 决定（渠道名去 `cj_qxl` 前缀取尾段）
  - 实测直链：`https://download.shurongdai.cn/qxl_v2.19.4_gwmain1.apk`
- 同链路暴露 eris 域 H5 接口群（当前 WAF 403，未证伪）：
  - `https://eris.shurongdai.cn/h5/v1/landing/login`
  - `https://eris.shurongdai.cn/h5/v1/landing/check/register`
  - `https://eris.shurongdai.cn/h5/v1/landing/get/theme`
  - earth 域短信验证码接口群（登录/注册用）

## 前置条件
1. UA 必须是桌面 Chrome（如 `Mozilla/5.0 ... Chrome/130`）。移动 UA 会被 WAF 直接拦 403（拦截页标识 m5）。
2. 本机记录代理会对 `*.shurongdai.cn` TLS 断连，curl 需加 `--noproxy '*'` 直连。
3. Accept/Referer 带全更稳：`Accept: application/json`、`Referer: https://landing.shurongdai.cn/`。

## 复现步骤

### 1. 官网二维码解出落地页入口
```bash
curl --noproxy '*' -o qr.jpg https://img.shurongdai.cn/group1/M00/00/4B/wKgX2GZ0Cv2AYZf3AACB7p10Udw051.JPG
python -c "import cv2; print(cv2.QRCodeDetector().detectAndDecode(cv2.imread('qr.jpg'))[0])"
```
判据：解码得到 `https://landing.shurongdai.cn/sceneslanding/src/p/qxl/m/2205d1/index.html?agentId=1000&c=cj_qxlgw_main1`，JPEG 400x400。

### 2. earth 版本接口（核心证据）
```bash
curl --noproxy '*' -H 'User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36' \
  -H 'Accept: application/json' -H 'Referer: https://landing.shurongdai.cn/' \
  https://earth.shurongdai.cn/earth/app/get/version
```
判据（成立）：HTTP 200 `{"code":0,"message":"成功","data":"2.19.4","success":true}` —— 无需任何认证即吐 APP 当前版本。

### 3. APK 直链拼接并下载
```bash
curl --noproxy '*' -o qxl.apk https://download.shurongdai.cn/qxl_v2.19.4_gwmain1.apk
```
落地页 JS 内嵌 Downloader 模块按 `https://download.shurongdai.cn/qxl_v<version>_<apkName>.apk` 规律拼接；apkName 来自渠道参数。

### 4. eris H5 接口群（当前 403，未证伪）
直连 `https://eris.shurongdai.cn/h5/v1/landing/login`、`check/register`、`get/theme` 均返回 403 WAF 拦截页（标识 m5 / cydn）。

## 失败常见原因
- **403 WAF（m5/cydn）**：移动 UA / 缺 Referer / 缺 Accept。换桌面 Chrome 全头直连重试；eris 域带完整浏览器头仍 403 时，需经真机或 APP 环境复现（APP 内 WebView 带额外头/签名）。
- **TLS 连不上**：本机代理对 `*.shurongdai.cn` 断连，加 `--noproxy '*'`。
- **版本接口拿不到**：确认走的是 earth 域而不是 eris 域路径。

## 后续打法建议
- APK 静态逆向（jadx）→ 提取 API 面、加密 key、签名算法，回打 eris/h5 接口
- earth 短信验证码接口群与登录注册接口是下一步主攻面