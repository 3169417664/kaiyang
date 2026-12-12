# faz 源站 35.234.41.165 零凭据面阴性收口

## 基线
curl -s -k -x socks4://36.37.244.41:5678 --resolve 92728065-faz.mm555.co:443:35.234.41.165 \
  -H 'Host: 92728065-faz.mm555.co' https://92728065-faz.mm555.co/
→ 200 8364 1.7s，md5 5994cc094d68780c7afad3b4e71a35ce；body 含「管理员登录」、textarea#pubkey×2、BEGIN PUBLIC KEY；
响应头 Server: nginx/1.22.1（同族 216.250.97.6 为 1.18.0，故需独立判定）。

## 命中一览（全部阴性）
| 类别 | 路径 | 结果 |
|---|---|---|
| 对照 | /zzqctl-nonexistent-a1b2 | 404 / 0B |
| 静态 | /appsettings.json, /appsettings.Production.json, /web.config, /web.config.bak, /.env, /.git/config, /.git/HEAD, /App_Data/, /logs/, /default/adminscript.min.js.map | 全 404 / 0B |
| 诊断 | /trace.axd, /elmah.axd, /elmah.axd/digest, /ScriptResource.axd?d=x, /WebResource.axd?d=x | 全 404 / 0B |
| nginx | /default, /default/ | 双 404 / 0B（alias 无缺口） |
| nginx | /Default/../web.config | 404 / 0B（先规范化） |
| nginx | /%2e%2e/appsettings.json, /..%2fweb.config, /%2e%2e%2fappsettings.json | nginx/1.22.1 原生 400 / 157B（md5 41bd5b8eb3e20f03ed54670782e358fd） |
| nginx | /stub_status | 404 / 0B |
| 80口 | http://35.234.41.165/ (Host faz) | 301 / 169B → https，不托管管理页 |

## 构建归属
GET /default/adminscript.min.js → 200 / 60596B / md5 f33c86b995986a3a0d7fdd1449aeb78e
= 与 .97.6 同构建（盘上 i3180/i3241b/i3269 同 md5）；216.250.96.42 为 67430B / 2a01ea6e03c2c94d18abbdf891761cf6。
60596B 构建内路由（离线 grep，无 /System/*）：/Member/Login, /ResultHistory/Index, /Member/Online, /Member/RefleshToken, /Notices/Msg, /Notices/WarningNotification, /Agent/GetWaring, /Cash/Message, /Cash/UnCheckedTransfer, /Home/ServerTime, /OddsManagement/Index, /OuterReportNew/BetDuplexDetailView, /OuterReportNew/BetZcView, /ReportNew/BetDuplexDetailView, /ReportNew/BetZcView。

## 判据警告
该机 404 响应耗时随机 1.4s–16.8s，部分随机路径 >75s 挂起 → **时间/超时不可作为存在性判据**，只看状态码+字节+md5；每发前必须清空 curl -o 目标文件，否则 000 记录会残留上一条 200 的 body。

## 出口
本轮稳定：socks4://1.20.254.32:4153、socks4://36.37.244.41:5678、socks4://49.229.36.171:4153；
175.139.201.193:4153 与 202.178.114.61:4145 本轮 000/30s；159.192.121.240:4145 为 geo 拒 403/11610。