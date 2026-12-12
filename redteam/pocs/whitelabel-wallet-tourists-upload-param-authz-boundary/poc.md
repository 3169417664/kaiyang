# tourists 上传参数级授权边界（已判否）

## 结论
| 参数 | 是否影响归属/落点 | 实测 |
|---|---|---|
| uid | 否（只做非空校验，是游客设备标识） | 5 个不同 uid → key 结构完全一致；uid="" → 500「游客标识不能为空」；缺 uid → 500「系统繁忙」；仅 AppUid 头 → 500「系统繁忙」 |
| name | 否（只决定扩展名白名单） | 同内容换 name → 同一 key；module=apk + filename=.apk → 500「非合理文件类型」；.png 进 wallet/apk/ → 200 |
| md5 | 否（完全被忽略） | 伪造 md5 为既有对象 md5 → 仍生成新 key；不带 md5 → 仍 200 |
| module | 只选目录 | 白名单 9 值：other/realName/avatar/apk/service/payment/order-pay/order-message/rewardFeedback；默认 service；kyc/logo/随机 → 500「数据错误，未知模块」 |

- 对象 key 恒为 `wallet/<module>/tourists/<yyyymmdd>/<yyyymmdd>-<snowflake>.<ext>`，无账号/uid 段 ⇒ 无法写进某个账号的 KYC/头像专属目录。
- 服务端按「module + 文件内容」去重：同字节重复上传返回同一 key（message 由「上传成功」变「SUCCESS」），去重键不含 uid。
- 登录态流程才是「归属」来源：先 `wallet/attach/signature?filename=<GUID>.<ext>&module=<m>` 拿 OSS policy → 直传 OSS → `wallet/attach/save/ossFile{md5=GUID,module,path}` 登记记录；该 save/ossFile 匿名 401。匿名上传响应无记录 id。
- read 侧：`/wallet/attach/tourists/{info,detail,get,download,list,page,getFile,url,signature}` 全 401；aaa 侧 info/detail/download → 404 No message available。唯一读取形式是上传返回的公网 OSS URL。

## 复测最小脚本
```bash
# uid 不参与 key：用不同内容隔离去重，观察 key 结构
curl -sS --noproxy '*' -X POST 'https://ytlaiqqb.mtmfxyme.wang/wallet/attach/tourists/upload' \
  -F 'chunkNumber=1' -F 'chunkSize=21' -F 'totalChunks=1' -F 'md5=deadbeef' \
  -F 'name=artex.png' -F 'uid=2147483647' -F 'file=@c1.bin;filename=artex.png;type=image/png'
# 换 uid=随机串、换文件内容再打一次，比较返回 key 是否有 uid 段（实测无）
# module 映射：-F 'module=kyc' → 500 数据错误，未知模块；-F 'module=avatar' → wallet/avatar/tourists/...
```

## 回捡条件
出现新 module 值、新 tourists 上传/读取叶、返回体新增记录 id、或前端出现按身份取上传物的接口时重开。