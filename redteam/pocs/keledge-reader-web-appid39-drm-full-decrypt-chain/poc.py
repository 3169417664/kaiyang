# 可知平台 reader web（AppId=39）签名伪造完整 DRM 解密链

盐 sdfaf&5%$jhkfsda，AppId=39/BridgePlatformName=kezhi_reader_web。签名 Token=sha1(按key小写升序、无分隔拼接 k=v + 盐)。

## 完整链（实测通过，比 KB 568 的 Code:22 更进一步）
1) POST /transfer/rsa/create (AppId=39) → PublicKeyPemStr + PrivateKeyPemStr（2048 位，每次新 keypair）。
2) POST /transfer/content/search (keyword 任意) → RecordCount=550721，ItemList[0].ExternalId 形如 P00011-01-978-7-5678-1703-6_1_1-Epub。分页 Cp/Ps 不生效，恒返 1 条。
3) GET api.keledge.com/net/content/GetReadUrl?ExternalId=<去掉 -Epub 后缀>&appId=12&token=sha1(sorted(k=v)+FEyfgrnkQ*!BiwYwY71daq4WQD) → Data 为 hreader readurl，含 contentexternalid(<ext>-Pdf)/organizationExternalId/AuthorToken/timestamp/AllowReadPercentage=1。
4) POST /transfer/aqr/commonauthorize (AppId=39)：commonAuthorzieParameters={"appid":"227","contentexternalid":<ext>-Pdf,"organizationExternalId":<from readurl>,"AllowReadPercentage":"1","timestamp":<from readurl>,"AuthorToken":<from readurl>}；authorzieParameters={"contentexternalid":...,"device":{"keyencrypttype":"rsa","devicekey":pub[:97]+base64(str(len(rs)+100))+rs+pub[97:]（rs=随机串）,"DeviceType":4,"Title":"电脑试读"},...}。→ Code:200 "成功"，NumberOfPages/SplitFileUrls/Key(344 字符 base64)。
5) Key base64decode=256 字节，PKCS1_v1_5(RSA.import_key(PrivateKeyPemStr)).decrypt → 16 字节 AES-128 密钥。
6) SplitFileUrls[i] 为 gateway.keledge.com/transfer/filetranslate/shorturl/... 短链，curl -L 跟 302（实际落到 renyou/cnmip:50002 content/stream），返回 AES 密文；AES-128-ECB+PKCS7 解密得 %PDF-1.7 明文分片。