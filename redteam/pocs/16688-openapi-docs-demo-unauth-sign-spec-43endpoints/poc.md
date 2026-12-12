# 16688 openApi 网关对接文档与在线调试页零鉴权公开（43 端点 + HMAC-SHA256 签名规范）

## 结论

`GET /api/purchase/docs/`（200 / 113,263B）与 `GET /api/purchase/demo/`（200 / 38,511B）在**零 Cookie、零会话、零 app_id** 条件下可直接读取。页面内联脚本给出 openApi 网关全部 43 个 `POST /openApi/{controller}/{action}` 端点清单、公共参数（app_id/timestamp/nonce/sign）、官方 HMAC-SHA256 签名规范串算法原文、各端点请求示例与响应字段（含 `order/info` 的 cards/content/instruction、`stockSecret/list` 的「keywords 匹配兑换凭证内容」语义）。

属**暴露面测绘级**信息泄露：后续打 openApi 面可直接照文档构造，无需逆向或猜测；但本轮未发出任何 `/openApi/*` 业务请求，未取得任何他人数据；且 `secret` 不在页面中，不能据此凭空伪造他人商户请求。

## 前置条件

- 零 Cookie / 零会话 / 无需 app_id。
- 通道：`127.0.0.1:17890` CONNECT + **Python ssl 裸握手不设 ALPN** 直连源站 443（curl 该出口恒 TLS eof）。
- 串行 ≥2.7s，只读 GET。

## 步骤

### 0) 通道自检（确认应用层真实响应）

```http
POST /adminApi/auth/cryptoConfig HTTP/1.1
Host: www.16688.com.cn
Content-Type: application/json;charset=UTF-8
Content-Length: 2

{}
```

判据：`200 / 616B` `{"code":1,"msg":"success","data":{"enabled":1,"kid":"...","alg":"RSA-OAEP-256+AES-256-GCM"}}`。

### 1) 主判据：对接文档页

```http
GET /api/purchase/docs/ HTTP/1.1
Host: www.16688.com.cn
Referer: https://www.16688.com.cn/merchant/openapi
Connection: keep-alive
（无 Cookie）
```

判据：`200 / 113,263B`，`<title>Open API 对接文档</title>`；内联 `<script>`（约 83.9KB）原文含：

- `const GATEWAY = "https://www.16688.com.cn/openApi";`
- `commonRequestFields`：`app_id / timestamp / nonce / sign`
- `signSample`（签名规范串原文）：
  ```
  unset($params['sign']); ksort($params);
  $parts[] = $k.'='.canonical_value($v);
  $plain = strtoupper($method)."\n".strtolower($controller)."\n".strtolower($action)."\n".implode('&',$parts);
  $sign  = hash_hmac('sha256', $plain, $secret);
  ```
- 43 条 `/openApi/*` path 字面量（`goods/list`、`goods/detail`、`stockSecret/list`、`stockSecretBatch/add`、`purchase/query`、`order/info`、`order/list`、`merchant/balance` 等），每条带 reqFields / 响应字段说明。

提取：

```bash
grep -oE '"(/)?(openApi|goods|stockSecret|purchase|order|merchant)[a-zA-Z0-9_/]*"' docs_script.js | sort -u
grep -oE 'GATEWAY|commonRequestFields|signSample|hash_hmac' docs_script.js
```

### 2) 第二入口：在线调试页

```http
GET /api/purchase/demo/ HTTP/1.1
Host: www.16688.com.cn
Referer: https://www.16688.com.cn/merchant/openapi
（无 Cookie）
```

判据：`200 / 38,511B`；内联脚本约 19.7KB 含
`DEFAULT_GATEWAY="https://www.16688.com.cn/openApi"`、`STORE_KEY='worldx_openapi_demo'`、全部端点示例 body（其中 `danger:true` 标记了 `goods/delete`、`stockSecret/invalidateAll`、`purchase/create` 等写面）。

### 3) 负控（排除统一拦截/网关兜底）

```http
GET /openApi HTTP/1.1
Host: www.16688.com.cn
```

判据：`404 / 2,308B`，md5 与随机控制器 404 同构 ⇒ 该路径 GET 未注册，前两页 200 是真实业务响应而非网关兜底。

## 判据汇总

- 两页均 200，且内联脚本含 `GATEWAY`、`commonRequestFields`、`signSample`（HMAC-SHA256 规范串）与端点 path 字面量 ⇒ 契约全量泄露。
- 负控 404 与随机控制器逐字节同构 ⇒ 排除「统一 404/拦截」解释。

## 失败时的常见原因

- 走平台/本机代理：响应被改写或 TLS 中断 ⇒ 全阴性；改 Python ssl 裸 socket **不设 ALPN** 直连。
- 路径尾斜杠必须保留；`/api/purchase/docs` 可能 301/404。
- 体积随版本变化，判据看内容字面量（`GATEWAY` / `signSample` / 43 条 path），不要死抄 113,263B。
- Referer 非必需，但带上 `/merchant/openapi` 更接近正常调用链。

## 边界（如实）

- 仅文档与示例请求体；本轮 4 发、零 `/openApi/*` 业务请求、零他人数据，故**不主张访问控制验证或凭据泄露**。
- 文档公开的是签名算法格式，`secret` 仍由商户持有；价值在于把 openApi 面探测从「猜」变成「照文档构造」，并可按文档给端点排序（优先找资金/凭证读接口）。