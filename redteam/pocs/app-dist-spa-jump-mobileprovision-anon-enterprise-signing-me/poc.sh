# App 分发 SaaS 共享企业描述文件匿名可读（jump.mobileprovision）

## 原理
「App 内测分发」类 SaaS 的 `jumpFileUrl` 固定指向 `/publicres/res/jump.mobileprovision`，
该文件被当作普通静态资源托管在分发域上，**没有任何鉴权**；且全平台租户共用同一份
（多个不同 appid 的 getinfo 返回同一 jumpFileUrl）。文件本身是 `DER Encoded PKCS#7 Signed Data`
（Apple 企业分发描述文件），内含签名身份元数据，用 `strings` 即可读出。

## 请求（零 Cookie / 零 Token）

```
GET /publicres/res/jump.mobileprovision HTTP/1.1
Host: <dist-host>
User-Agent: Mozilla/5.0 (...)

HTTP/1.1 200 OK
Content-Type: application/octet-stream
Content-Length: <约 5-20 KB>
Last-Modified: <date>
```

文件路径的两种取法：

```
# a) 从应用元数据里取（推荐，不用猜名字）
GET /clientapi/app/getinfo?appid=<appid>&android=true&lang=en_US
-> {"code":0,"data":{"appid":"<appid>","name":"<AppName>","bid":"<bundle-id>",
                     "jumpFileUrl":"/publicres/res/jump.mobileprovision", ...}}

# b) webclip 也会给同一个字段
GET /clientapi/app/webclip?appid=<appid>  -> data.jump = /publicres/res/jump.mobileprovision
```

## 解析（本地，无需 openssl 验签）

```bash
file jump.mobileprovision
# -> DER Encoded PKCS#7 Signed Data

strings -a jump.mobileprovision | grep -A1 -E \
  '<key>(TeamName|TeamIdentifier|application-identifier|UUID|ProvisionsAllDevices|CreationDate|ExpirationDate)</key>'
```

典型输出形态（值已脱敏）：

```
<key>TeamName</key>                 <string><TEAM_NAME></string>
<key>TeamIdentifier</key>           <string><TEAM_ID></string>
<key>application-identifier</key>   <string><TEAM_ID>.<bundle-id></string>
<key>UUID</key>                     <string><uuid></string>
<key>ProvisionsAllDevices</key>     <true/>
<key>CreationDate</key>             <date>20xx-xx-xxT..Z</date>
<key>ExpirationDate</key>           <date>20xx-xx-xxT..Z</date>
# 注意：无 ProvisionedDevices 列表 => 企业 distribute-all 型，可装任意设备
```

## 跨租户共用性证明

```bash
for id in <appid1> <appid2>; do
  curl -sk --noproxy '*' "https://<dist-host>/clientapi/app/getinfo?appid=$id&android=true&lang=en_US" \
    | jq -r '"\(.data.appid)\t\(.data.jumpFileUrl)"'
done
# 两个 appid 输出同一 /publicres/res/jump.mobileprovision => 平台级共享信任根
```

## 阴性对照

```bash
# 随机对象必须 404（否则命中只是"泛化兜底静态处理器"）
curl -sk --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' \
  'https://<dist-host>/publicres/res/<rand>-object-7731.bin'
# -> 404 <小体积 nginx 页>

# 桶列举：返回 SPA html 而非 XML => 不可列举，只能读已知静态文件
curl -sk --noproxy '*' 'https://<dist-host>/?list-type=2' | head -c 200
```

## 影响 / 边界

- 文件**不含私钥**，单独无法签名任何包 → 本条自评 **low**。
- 但它暴露:① 运营主体（TeamName）；② 企业 TeamID 与 application-identifier（可用于在同族域名/证书/
  其它资产里做同源归并）；③ 「ProvisionsAllDevices=true」这一事实（说明该 Team 有企业分发能力）。
- 升级条件：一旦任一渠道泄漏配套的企业分发证书私钥（同桶 `siteadmin/` 私有目录、IPA 包内 p12+口令、
  历史对象存储），即可用已泄露的 TeamID/AppID 批量伪造可安装到任意设备的签名包 → 影响跳到 high/critical。

## 常见失败

| 现象 | 原因 |
|---|---|
| 200 但 file 是 HTML | 用了主站域/SPA 回落，或被代理/CF 挑战页替换 |
| file 是 HTML 且体积很小 | 走了系统代理，需 `--noproxy '*'` |
| 404 | 文件名不对：改从 getinfo 的 `jumpFileUrl` / webclip 的 `jump` 取，不要硬猜 |
| strings 无 TeamName | 下载到的不是 PKCS#7（先 `file` 复核） |
| 想从中取私钥 | 描述文件只含证书与授权声明，不存在私钥 |

## 关联
- 元数据面：`app-dist-spa-clientapi-getinfo-webclip-unauth-appid-enum`
- 安装链拖 IPA：`app-dist-spa-inhouse-plist-osskey-unauth-ipa-download-chain`