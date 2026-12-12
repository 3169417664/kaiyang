# 钱小乐APP v2.19.4 客户端逆向: API全接口面 + AES/MD5签名协议

## 概述
由 APK 直链下载客户端, 反编译提取出完整业务 API 面与请求签名/加密协议, 并实测签名被生产网关接受。

## 关键成果
- 主 API: `https://pluto.shurongdai.cn`(appId=17); spore=https://user.shurongdai.cn:8443, orion=https://orion.shurongdai.cn:8443; daily/stage 环境域名同链曝光(dymapi/stage-api.shurongdai.cn)
- 签名协议(v2.14.0+):
  - `data = AES-ECB(str(timestamp_ms), key='8HvTqMh0lu9U7bXTpR1Q7mJZChQtYb1B')`，base64 后 URL-safe 化（+→-、/→_、去掉=）
  - `sign = md5(data + 'dfgd5rd6g2dfgdf3r8df74vxdgse3gr7s5fsd2')`
  - POST form 字段: timestamp / appId / data / sign
- 80+ 业务接口: /v1/bankcard/get/bind/list, /v1/idcard/info, /v1/basicInfo/query, /v1/linkman/info, /v1/loan/get/list, /v1/submitLoan/submit, /v1/repay/get/list, /v1/small/money/withdraw, /v1/index/uniteProduct 等

## 复现步骤
1) 下载 APK（前置: curl --noproxy '*' 直连，记录代理对 *.shurongdai.cn TLS 断连; okhttp/Chrome UA）:
   `curl --noproxy '*' -o qxl.apk https://download.shurongdai.cn/qxl_v2.19.4_gwmain1.apk` → 200, 73104709 bytes
2) unzip 提取 assets/index.android.bundle（明文 Metro JS bundle），grep 出 ONLINE_HOST/appId/接口路径/签名常量
3) 构造签名并请求（判据: 返回业务码 JSON 而非 WAF 拦截页）:
   `POST https://pluto.shurongdai.cn/v1/index/uniteProduct  form: timestamp&appId=17&data&sign`
   → `{"code":10201,"message":"miss Authentication param"}` = 签名通过, 仅缺鉴权头

## 卡点/失败常见原因
- 10 个用户数据接口均回 10201：鉴权头由 native 层 NativeNet 添加；classes.dex 是加固壳(com.Install/Proxy, xloader native)，assets/A3AEECD8.dex 加密
- assets/key/* 为拆分密钥 Part2(如 PlutoSign_AESKeyPart2=FFHGQK 等)，Part1 在 native 层组装 —— 下一步: frida hook NativeNet 或脱壳提取鉴权头字段名; 或经 H5(Kaku) 侧找明文 token 头
- WAF 对 /v1/tourist/index/uniteProduct、/v1/common/user/info、/v1/index/quota/info、/v1/idcard/info 直接回 403 拦截页
- 走记录代理会被 TLS 断连，必须 --noproxy 直连

## 修复建议
更换硬编码 AES key/blurString、接口签名引入服务端 nonce、关闭版本接口非预期访问验证、收敛 daily/stage 环境域名公网暴露。