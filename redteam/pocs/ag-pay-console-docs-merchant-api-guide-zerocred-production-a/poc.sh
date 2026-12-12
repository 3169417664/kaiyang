# AG Pay Console 商户 API 对接文档零凭据可读（文档目录被公开）

## 前置条件
- 目标为 AG Pay Console / agzhifu-api（NestJS 支付后台），同一 IP/边缘节点上承载多个租户 vhost。
- 无需任何 Cookie / Authorization / 会话。
- 必须直连：`curl --noproxy '*'`（走平台 mitm 代理会改写响应或 TLS 中断，是本类目标最常见假阴性来源）。
- 必须带**已绑定的租户 Host 头**；裸 IP 无 Host 常落到默认 vhost/404。

## 复现

```bash
IP='<边缘IP>'; VH='<租户vhost>'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'

# ① 主判据：文档零凭据可读
curl -sS -k --noproxy '*' -D - \
  "http://$IP/docs/ag-pay-merchant-api-guide.html" \
  -H "Host: $VH" -H "User-Agent: $UA" -o doc.html -w '\n[%{http_code} %{size_download}B]\n'
# 命中：200 + text/html + 4~5KB；正文首段形如「正式 API 地址：https://<未登记生产域>/api」

# ② 抽走泄露的资产与契约
grep -oE 'https://[a-z0-9.-]+/api' doc.html | sort -u
grep -oE '/(api|docs)/[A-Za-z0-9_/{}:.-]+' doc.html | sort -u

# ③ 第二份拷贝：MIME 伪装为 Word，内容仍是 HTML（同源）
curl -sS -k --noproxy '*' -D - \
  "http://$IP/docs/ag-pay-merchant-api-guide.doc" \
  -H "Host: $VH" -o doc.doc -w '\n[%{http_code} %{size_download}B]\n'

# ④ 必备对照：证明同站业务 API 鉴权在岗（不是整站失控）
curl -sS -k --noproxy '*' "http://$IP/api/auth/me" -H "Host: $VH" -w '\n[%{http_code}]\n'
# 期望：401 + {"message":"请先登录","error":"Unauthorized","statusCode":401}

# ⑤ 泄露域名的解析（该类 API 域通常只解析到 Cloudflare anycast，真实源站需另做扩线）
getent hosts <文档中泄露的域名>
```

## 判据
- ① 200 且返回完整对接文档正文 ⇒ `/docs/` 目录未鉴权；
- ② 文档明文给出「正式 API 地址：https://<域名>/api」，且该域名不在既有资产图、仅解析到 Cloudflare ⇒ **未登记生产入口被交付给未认证访问者**（这是主要危害，而不是文档文字本身）；
- ③ 对照业务 API 返回 401 ⇒ 排除「整站无鉴权」，定性为文档目录被有意/无意公开；
- ④ 同族路径一并扫：`/docs/`、`/docs/index.html`、`/api/docs`、`/api-docs`、`*-guide.html`、`*-guide.doc`。

## 泄露出来的作战手册内容（可直接复用）
- 登录与鉴权：`POST /api/auth/login` → `accessToken`，有效期 8 小时；
- 代收下单：`POST /api/orders/collection`，必须携带 `Idempotency-Key`，且**请求服务器出口 IP 必须已加入 API 白名单**；
- 代付下单：`POST /api/orders/payout`，`amount` 不超过 350000；
- 查单：`GET /api/orders`；反查/退款：`/api/orders/:id/reverse-query`；
- 文档含 `payeeAccount`、`channelCode`、`amount`、`Idempotency-Key` 的完整 curl 示例，可照抄做契约级验证。

## 影响与边界（别虚高）
- 仅 low：信息暴露，未取得任何权限、未创建任何订单、未触碰资金。
- 复用价值两层：① 拿到未登记的正式生产 API 域名，扩线（证书反查/历史 DNS/子域枚举）；② 把「猜接口」变成「照文档验证」，省掉契约还原。
- 出口 IP 白名单是真实存在的门：业务接口会拒非白名单来源。失败时先怀疑出口不在白名单，不要误判为「接口不存在」。

## 失败时的常见原因
- 404 / 403：Host 头不是该 IP 上已绑定的租户域；换文档里出现过的其他租户域，或换同节点其他边缘 IP。
- 200 但正文被截断/替换成挑战页：经 mitm 代理，改 `--noproxy '*'` / `requests trust_env=False`。
- 只取到 .html 取不到 .doc（或反之）：部署只保留了一份，命中任一即成立。
- 泄露域名 ping 不通 → 只解析到 CDN anycast，属正常；真实源站需 FOFA 证书反查或历史 DNS 另行扩线。