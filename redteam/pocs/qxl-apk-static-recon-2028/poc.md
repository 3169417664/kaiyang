# 下载
curl --noproxy '*' -A 'Mozilla/5.0 (Linux; Android 10)' -o qxl.apk https://download.shurongdai.cn/qxl_v2.19.4_gwmain1.apk
# 走记录代理会 TLS unexpected eof，必须 --noproxy 直连 → 200 73104709B

# 结构
- RN bundle: assets/index.android.bundle (2.5MB 明文，Metro 打包未混淆业务常量)
- 加固: 通付盾 SecShell (assets/maindata/version v3.2.2.10, xloader/j2c/aopAntiDebug v8.91)
- 密钥: assets/key/*KeyPart2 分片(明文)，Part1 在 native 拼接
  Common_AESKeyPart2=ARA26C PlutoNet_AESKeyPart2=FGDEBC PlutoSign_AESKeyPart2=FFHGQK Slog_AESKeyPart2=Fwnw7p Victoria_AESKeyPart2=7w2hOameCkR}
  另有 CommonRSA/PlutoRSA PKCS8 私钥 Part2、SlogRSA/SporeRSA 公钥 Part2（二进制）

# 环境 host 常量（bundle 内 e.XXX_HOST）
ONLINE: pluto(主API,appId=17,channel=qxl_app) orion:8443(user:8443=spore) w.shurongdai.cn/wallet h5.shurongdai.cn/Kaku
STAGE/DAILY: stage-api dymapi dym d1 stage1

# 请求链
JS -> NativeModules.NativeNet.nativePostPromise(path, params, headers)
header 'ENCRYPT-REQUEST':'true' / 'ENCRYPT-RESPONSE':'true' 控制原生加密层(AES/RSA 分片密钥)

# 高价值接口（pluto.shurongdai.cn）
/v1/submitLoan/submit|resubmit|queryLoanResult|loanCalculate
/v1/loan/get/list|detail  /v1/quota/get/record  /v1/repay/get/list|info|detail  /v1/repay/submit
/v1/idcard/info|upload  /v1/bankcard/get/bind/list|send/captcha|submit/captcha
/v1/linkman/info|update  /v1/basicInfo/*  /v1/common/user/info  /v1/index/new/quota/info
prada.shurongdai.cn/prada/applyinfo/getWeiZhongSign
客服: http://47.94.236.251:28080/ut_webcall/ut_chat/guest_mobile.html
内网泄漏: http://172.30.4.103:8088/note/test/4-6  推广: sbkcq.tantanyou.com
megvii/webank 人脸 OCR: api.megvii.com/faceid/v5