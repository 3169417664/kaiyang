# keledge reader web 内容授权签名伪造
签名算法(setTokenStr):
  keys -> k=v(原大小写) -> 按小写key排序 -> 无分隔拼接 -> + 盐 -> SHA1(hex小写)
reader web(reader h5): AppId=63, BridgePlatformName=kezhi_h5, 盐=jfdxxx6P(^ds*)afdd*
  rsa/create: 字段 ApiName=/rsa/create + random/nonce/timestamp(UTC YYYY-MM-DD HH:mm:ss)/appversion=1.9.7/apiversion=1.0 -> 返回 PrivateKeyPemStr+PublicKeyPemStr
  commonauthorize: ApiName=完整URL https://gateway.keledge.com/transfer/aqr/commonauthorize
    commonAuthorzieParameters=JSON{appid,contentexternalid,organizationExternalId,AllowReadPercentage,timestamp,AuthorToken}
    authorzieParameters=JSON{contentexternalid,organizationExternalId,isOnline:true,device{keyencrypttype:'rsa',devicekey:publicKey.slice(0,97)+device+publicKey.slice(97),DeviceType:4,Title:'电脑试读'},FromSalePlatformTitle:'',userinfo{nickname:'未登录',ExternalId:'未登录'}}
    响应 Data: NumberOfPages + SplitFileUrls[全量分页] + Key(RSA-OAEP加密的AES内容密钥, 用客户端私钥解)
GetReadUrl: appId=12, 盐=FEyfgrnkQ*!BiwYwY71daq4WQD -> 换取 AuthorToken(AllowReadPercentage=1 试读令牌仍返回全书全量地址)