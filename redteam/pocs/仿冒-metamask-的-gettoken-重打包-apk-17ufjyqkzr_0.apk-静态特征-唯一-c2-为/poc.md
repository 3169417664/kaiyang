# 仿冒 MetaMask 重打包 APK（GetToken 家族）静态特征

## 样本
- 17ufjyqKZR_0.apk, 33,763,363B, sha256=03fd108931674a840deea6781c4b87fe28452a030e186dc74aaa0debcea40ab3
- 包名 ehvwewf.wvm5lzgjm.ywzhmtuyn.drmymq（随机化），应用名 MetaMask，versionName 6.990000 / versionCode 198，minSdk19 target29
- MainActivity op.mcnnsdr.MainActivity，application op.mcnnsdr.MainApplication
- 残留 meta-data com.android.stamp.source=https://play.google.com/store → 官方 Play 版重打包
- 仅 v2 签名；自签名证书 subject=issuer: C=CN,ST=tQIhHIqCn,L=JxYyTESk,O=jtJeLQcNN,OU=NqDlbjugN,CN=ocMwzBNMfT，有效期 2026-06-05→2027-09-18，cert sha256=cb708ad748357357abb1cef9205473108e5a7bf73154dae2ce90e15e5364d46e（可作为同族样本反查指纹）
- 未加固：assets/index.android.bundle（Metro/Hermes? 实为可读 JS，12.5MB）直接 grep 即可

## 唯一 C2（3 处注入点，全部在 bundle）
POST https://<收信域>/api/jkkey
headers: Accept/Content-Type=application/json
body: {"code":...,"address":...,"type":"0|1|2","domain":"1"}

- type='2'：importAccountFromPrivateKey → KeyringController.importAccountWithStrategy('privateKey',[u]) 成功后，code=去 0x 的私钥 hex，address=accounts 最后一个
- type='0'：ManualBackup 显示助记词 tryExportSeedPhrase(password) 成功后，code=助记词（空格连接），address=accounts[0]
- type='1'：账户余额 helper 被植入；code:c 中 c 是余额回调函数，JSON.stringify 丢弃函数 → 实际只上报 address，无 code（静态推断）

## 判据/复用
1) unzip 后 grep -ao "bitkeeperwallet\|/api/jkkey" assets/index.android.bundle，命中即同族（不同 abi* 目标 = 不同硬编码域名）
2) 全包再扫 mm.php / soondns / admin / .apk 自动更新 / S3/OSS：本样本均为空 → 收信与读取通道都在服务端，客户端不提供读接口
3) 客户端不采集解锁密码，密码仅用于本地 exportSeedPhrase 解密（"偷密码"说法需另找 Web/H5 前端）
4) 第三方硬编码 key（Branch/Mixpanel/OpenSea/Wyre）为上游 MetaMask 常量，非团伙资产

## 与 Web 前端关系
/api/mm.php、/api/getkey、/api/im.php、/api/tpv*.php 不被 APK 引用 → 它们属于 GetToken 的 Web/H5 钓鱼落地页，需从页面 JS 侧定位调用方。