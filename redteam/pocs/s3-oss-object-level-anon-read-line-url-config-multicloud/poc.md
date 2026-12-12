# S3/OSS 对象级匿名可读：客户端线路配置 /line/line-url 外泄

## 1. 漏洞形态

对象存储桶策略只放行对象读取（s3:GetObject / oss:GetObject），但**关闭 ListBucket**。
结果：
- `GET /?list-type=2` → **403 AccessDenied**（不可枚举）
- `GET /line/line-url` → **200 + 完整 JSON**（可读）
- `PUT /<probe>.txt` → **403**（不可写）

这是“对象级公开”而非“桶公开”，扫描器只看 ListBucket 会漏报。

## 2. 请求模板

### 2.1 对照：列举（预期失败）
```http
GET /?list-type=2 HTTP/1.1
Host: <BUCKET>.s3.<REGION>.amazonaws.com
```
```
HTTP/1.1 403 Forbidden
<Error><Code>AccessDenied</Code><Message>Access Denied</Message></Error>
```

阿里云：
```http
GET /?prefix= HTTP/1.1
Host: <BUCKET>.oss-cn-<REGION>.aliyuncs.com
```

### 2.2 命中：匿名读对象（预期 200）
```http
GET /line/line-url HTTP/1.1
Host: <BUCKET>.s3.<REGION>.amazonaws.com
```
```
HTTP/1.1 200 OK
Content-Type: application/json

{"code":0,"data":[
  {"en":"global3","lineUrl":"https://line-a.example.com","otcUrl":"https://line-a.example.com/otc"},
  {"en":"line14","lineUrl":"https://line-b.example.net", "financialUrl":"https://line-b.example.net/fin"}
]}
```
（实际响应中 `lineUrl`/`otcUrl`/`financialUrl` 为真实业务线路域，此处已替换为示例值。）

阿里云同构：
```http
GET /line/line-url HTTP/1.1
Host: <BUCKET>.oss-cn-<REGION>.aliyuncs.com
```
```
HTTP/1.1 200 OK
Content-Type: application/json
（同结构 JSON，约 0.2–1.2 KB）
```

### 2.3 加速端点（客户端真实流量可能走这里）
```
https://<BUCKET>.s3-accelerate.amazonaws.com/line/line-url
https://<BUCKET>.oss-accelerate.aliyuncs.com/line/line-url
```
同一对象在加速域上权限一致，必须一并测，否则会漏。

### 2.4 写探针（判定危害上限）
```http
PUT /probe-<rand>.txt HTTP/1.1
Host: <BUCKET>.oss-cn-<REGION>.aliyuncs.com
Content-Type: text/plain

probe
```
```
HTTP/1.1 403 Forbidden
<Error><Code>AccessDenied</Code>
<Message>You have no right to access this object because of bucket acl.</Message>
<EC>0003-00000001</EC></Error>
```
403 → 只读不可写，不能做客户端线路劫持。

## 3. 命令速用

```bash
# AWS S3
curl -sS --tlsv1.2 --tls-max 1.2 -D h.txt -o line.json \
  "https://<BUCKET>.s3.<REGION>.amazonaws.com/line/line-url"

# 阿里云 OSS
curl -sS --tlsv1.2 -D h2.txt -o line2.json \
  "https://<BUCKET>.oss-cn-<REGION>.aliyuncs.com/line/line-url"

# 批量：桶 × 端点 × 对象键
for b in <BUCKET1> <BUCKET2>; do
  for u in "https://$b.s3.amazonaws.com" \
           "https://$b.s3-accelerate.amazonaws.com" \
           "https://$b.oss-cn-hongkong.aliyuncs.com" \
           "https://$b.oss-ap-northeast-1.aliyuncs.com" \
           "https://$b.oss-accelerate.aliyuncs.com"; do
    for k in /line/line-url /line/line-url-2; do
      code=$(curl -sS -o "out_${b}_$(echo $u|md5sum|cut -c1-6)_$(basename $k).json" \
             -w '%{http_code}' --max-time 15 --tlsv1.2 --tls-max 1.2 "$u$k")
      echo "$code $u$k"
      sleep 2
    done
  done
done
```

## 4. 判据与误报排除

| 观察 | 结论 |
|---|---|
| `GET /?list-type=2` 403 | 仅“不可列举”，**不能**据此判定对象不可读 |
| `GET /line/line-url` 200 + JSON `{"code":0,"data":[...]}` | **命中**，对象级匿名可读 |
| 200 但 body 以 `<!DOCTYPE html>` 开头 | SPA/网关回落，非命中 |
| 200 但为 `<Error><Code>...</Error>` XML | 通常仍是错误（某些 CDN 会包 200），看 XML Code |
| 301 + `PermanentRedirect` | 桶在别的区域，按 Location 换 region 重试 |
| `NoSuchBucket` | 桶名/区域不对，或桶不存在 |
| PUT 403 `bucket acl` | 只读，危害限于信息泄露 |

内容判据：JSON 中出现多个不同注册域（lineUrl/otcUrl/financialUrl），即“客户端后端线路全集”泄露。

## 5. 对象键从哪来

客户端不会告诉你完整桶路径，键名线索来源：
1. 前端 SPA bundle / app 配置接口：`grep -oE '"/?line/[a-z0-9._/-]+"'`、`lineUrl`、`line-url`；
2. APK / 小程序包内 assets、strings：`grep -a -E 'line-url|lineUrl|oss-cn|s3\.'`；
3. 应用配置接口回显（未授权 config endpoint 常直接给出桶域名 + 对象键）；
4. 证书 SAN / CNAME 指向 `*.s3.*`、`*.oss-*`；
5. 报错回显、邮件模板、客服话术里的下载链接（取其 path 即对象键）；
6. 同前缀变体猜测：`/line/line-url-2`、`/line/config.json`、`/config/line.json`。

## 6. 危害与后续

- 直接泄露客户端全部备用线路域（含 OTC/金融子路径），等于拿到后端资产清单；
- 线路域通常共享同一后端，可继续做 API 前缀枚举（`/v3/api-docs`、`/api/config/public` 等）；
- 若发现指向临时隧道域（`*.lhr.life`、`*.ngrok.io` 等）的备份配置，说明存在运维备用通道，可作为横向/持久化线索；
- 桶根不可写 → 无法篡改配置做线路劫持；一旦 PUT 返回 200 且回读一致，应立刻升级为 high/critical 并评估钓鱼与资金劫持风险。

## 7. 修复建议（给客户）

- 桶策略显式拒绝匿名 `s3:GetObject`，配置对象改用预签名 URL（短 TTL）或经鉴权 API 下发；
- 配置对象与静态资源分桶，静态资源桶不应存放业务路由/后端域信息；
- 开启 S3 Block Public Access / OSS 阻止公共访问，并定期用 ACL 审计脚本复核。

## 8. 白标多桶集群的横向拓展打法（补充实测）

同一客户端品牌常按环境/区域/白标开多个桶，配置键名完全一致，因此**不要只测一个桶**：

- 命名规律：`<品牌>-files`、`<品牌>26-files`（年份/版本后缀）、`<品牌>dev`（开发环境）；
- 区域要穷举：`oss-cn-hongkong`、`oss-cn-hangzhou`、`oss-ap-northeast-1`、`oss-ap-southeast-1`，以及 `oss-accelerate`；
- 命中一个后，把桶名前缀代入其他区域/后缀批量试，常能再拿到开发/白标桶（开发桶配置更松、线路更多）；
- 每个桶的 `lineUrl` 集合取并集，去重后就是该体系最全的后端线路清单；
- 每个桶都补做一次 `PUT` 探针，逐个确认是否可写（不同桶策略可能不同，只有一个可写就足以做配置劫持）。
