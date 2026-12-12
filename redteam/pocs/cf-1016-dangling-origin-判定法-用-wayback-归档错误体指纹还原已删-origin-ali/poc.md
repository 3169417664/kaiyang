# CF 1016 dangling-origin 判定法（实测于 img.seagm.com）

## 症状
- `curl -k https://img.seagm.com/` → HTTP/2 530，body 17B `error code: 1016`
- `curl https://img.seagm.com/cdn-cgi/trace` → 200，`h=img.seagm.com colo=ATL`（CF zone 仍托管）
- 1016 = CF 解析不到 DNS 记录所配置的 origin 主机名（NXDOMAIN），≠ 后端宕机（后者是 521/522/523）

## 判别“桶删除 vs 自定义主机名删除”（关键实验）
阿里云 OSS / AWS S3 对桶终点做通配 DNS：不存在桶名同样解析出 IP。
```
curl 'https://dns.google/resolve?name=zzznonexistent9x7q2.oss-cn-hongkong.aliyuncs.com&type=A'
# Status 0 且有 IP ⇒ 桶被删只会得到 NoSuchBucket XML，不可能 1016
```
因此 1016 只能来自 origin 是一个被删除的「自定义主机名」（如 seagmcdn.com / seagm.com 下的子域），而非 `*.aliyuncs.com` 桶端点。

## 用 Wayback 还原历史 origin 服务商
```
curl -D - 'http://web.archive.org/web/20171130002827id_/http://img.seagm.com/robots.txt'
# 回 400 application/xml，body: <Code>InvalidBucketName</Code><HostId>img.seagm.com</HostId>
# 头 X-Archive-Orig-X-Oss-Request-Id ⇒ 阿里云 OSS
```
再看更晚的快照是否变 530（本例 2019-08 已变 530），即可确定 origin 主机名被删的时间窗。

## 归属与接管可行性
- RDAP 查候选根域：`https://rdap.verisign.com/com/v1/domain/<root>` 看到期/NS/status。
- 自有且锁定的根域子域（seagmcdn.com 到期 2027、status clientDeleteProhibited）第三方不可注册 ⇒ 不构成外部 subdomain takeover。
- CT（crt.sh）与被动 DNS（mnemonic/rapiddns）里若从无 image/origin 主机的独立证书/CNAME，进一步说明 origin 只走通配符、历史 CNAME 未被公开记录。

## 结论口径
「dangling origin 成立（CF 记录存活 + origin NXDOMAIN）」不等于「可接管」。只有 origin 落在第三方可注册/可认领的命名空间时才算接管成立。