# Haze Card AI 9999 端口明文 HTTP 平行入口（与 443 同后端）

## 结论

`http://<IP>:9999` 不跳转 HTTPS，直接以明文提供与 `https://<域名>/` **完全同源**的生产前端与业务接口，无 HSTS、无证书。三组独立对照（首页、主包、`/api/v1/public/catalog`）的 sha256 全部相同，证明是同一生产后端实例的平行明文入口，而非独立测试环境。

## 复现（零凭据、只读 GET）

```bash
IP=212.129.221.210; P=9999; DOMAIN=www.hazewang.cn

# 1) 首页
curl -sS --noproxy '*' -D 9999.hdr -o 9999_index.html "http://$IP:$P/"
# HTTP/1.1 200 OK
# Server: nginx
# Content-Type: text/html; charset=utf-8
# Content-Length: 23857
sha256sum 9999_index.html
# a6241a071ed6c0e26f3c906e390364bdbac563f634b9fb3ef8fa4e5da81f717b

curl -sS -k --resolve $DOMAIN:443:$IP -o 443_index.html "https://$DOMAIN/"
sha256sum 443_index.html   # 同上，逐字节一致

# 2) 业务接口（动态，排除静态缓存假同源）
curl -sS --noproxy '*' -D cat.hdr -o 9999_cat.json "http://$IP:$P/api/v1/public/catalog"
# HTTP/1.1 200 OK / application/json / Content-Length: 14606
# {"site":{"tenantId":"haze","name":"Haze Card AI",...,"customerServiceQrUrl":"https://.../wang.jpg"},"categories":[{"id":"chatgpt",...}]}
sha256sum 9999_cat.json   # 529144d784c4a11b96748c5e6caf9626d500309cd07ddbf78da5858e239430b9
curl -sS -k --resolve $DOMAIN:443:$IP -o 443_cat.json "https://$DOMAIN/api/v1/public/catalog"
sha256sum 443_cat.json    # 完全相同

# 3) 主包（构建同一性）
curl -sS --noproxy '*' -o 9999_main.js "http://$IP:$P/assets/index-DMNPjM8q.js"
# 570976B；与 443 同路径 sha256 均 2de68b6eed3382e109e0a9ced8e5ea71db8ef2bacfef8da77d08a2fcd8defb59
```

## 判据

1. `9999` 响应头**无** `Location`、**无** `Strict-Transport-Security` ⇒ 不存在"强制跳转"策略。
2. 首页 + 主包 + `/api/v1/public/catalog` 三组 sha256 与 443 **全部相同** ⇒ 同一构建、同一后端。
3. `Server: nginx`，仅 HTTP/1.1 明文，未启用 TLS。

## 该明文面承载的敏感契约（来自主包字符串，本次未实测 POST）

- `POST /api/v1/affiliate/auth/login` —— 推广/联盟登录（口令）
- `POST /api/v1/public/payments/alipay/create` —— 支付下单
- `POST /api/v1/public/orders` / `POST /api/v1/public/orders/query` —— 下单与订单查询
- `GET  /api/v1/public/catalog` —— 商品目录（已实测明文可读）

即：同一链路上的中间人可直接读取/篡改登录口令、订单与支付参数，且 `:9999` 是绕过 443 侧 CDN/WAF 规则的平行入口。

## 常见失败原因

| 现象 | 原因 | 处理 |
|---|---|---|
| 403 / 502 / 000 | 走了本机或平台 mitm 代理 | 必带 `--noproxy '*'` |
| 404 / SPA 回落 | 用域名 Host 打 IP:port，被 vhost 分流 | 改 `Host: <IP>:<port>`，或试 `Host: <域名>` |
| 只有首页 sha256 一致 | CDN 静态缓存 | 必须用 `/api/` 动态响应做对照 |
| 9999 不可达 | 出口 ACL / 端口未放行 | 换出口或放弃该面，勿无限重试 |

## 范围说明

本次仅 12 发只读 GET，未提交任何写入、未做口令尝试；`/api/v1/affiliate/auth/login` 与支付建单面未实测。