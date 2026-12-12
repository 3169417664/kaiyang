## 结论
- *Trans 家族真实快照后缀：`/language/en.json` 与 `/language/zh.json`（两个语言是独立对象，体积略有差异）。
- 无效后缀（均落 310B / md5 efc88b8c… 的 OSS 404 壳，与站点根域无关）：`/currency/USDT/language/{en,zh}.json`、`/default.json`、`/currency/USDT.gzip.json`、`.json`、`/language/{en,zh}.gzip.json`、`.gzip.json`、`/currency/USDT/language/zh/osType/4/platformType/5.json`。
- 解码链：base64 → `openssl enc -d -aes-128-ecb -K 7468616e6b732c70696734636c6f7564 -nopad` → 直接是 JSON（本家族无需 gunzip；若明文首字节 1f8b 再 gunzip）。
- 明文结构：`{"code":1,"data":[{"transName":"...","transId":123,"lang":"en","transContent":"..."}],"siteCode":"1659","time":...}`。

## 价值判断
- 不含口令、私钥/助记词、支付通道 sign_key、管理员凭据、会员/出款/流水数据 —— 只是 UI 翻译，**不要**当敏感数据上报。
- 可用增量：①枚举平台功能面（withdrawal password、merchant transfer records、club rebate/shareholding/sub-account 等后台语义）；②翻译值里常藏站外品牌/推广域名与 t.me 频道（6g.com 一份 88 个）；③个别 transName 本身是内部系统 URL（feedback/工单 …assigntome 路由），可作内部系统定位线索（域外，勿直接请求）。

## 复现
```
curl -sS --http1.1 -H "User-Agent: $ARTEX_UA" \
 https://<根域>/hall/api/backstage/customer/getCocosTrans/language/en.json -o b.b64
openssl enc -d -aes-128-ecb -K 7468616e6b732c70696734636c6f7564 -nopad -in b.b64 | head -c 300
```

## 陷阱
- 首次请求偶发 curl(35) TLS unexpected eof：记「未测」，8s+ 后重试 1 次。
- 偶见 403/332B 正文为 "Fortinet Secure DNS Service Portal — Web Page Blocked!"（无 CF/OSS 头）：是出口链路内容过滤网关的伪响应，不是目标行为，换出口复测。