# hGame /open/v2/site/runtimeConfig 匿名跨租户读取站点配置（含支付商户 appId + 验签 signKey）

## 适用面 / 前提
- 目标是 hGame 系多租户博彩站群：同一后端按 `gameTableId` 承载多个运营方；前端为静态托管（S3/CloudFront 或自建桶），API 在独立域。
- 端点：`GET /open/v2/site/runtimeConfig`（与 `/open/pay/getPayPageParams` 返回同一套站点运行时配置）。
- **零账号零 Cookie：整条不带 `Authorization`**。带上任意会员 token 反而会把租户绑定到 token 所属租户 —— 这正是证明「匿名分支漏挂鉴权」的对照，不是端点不可用。
- 必须直连 API 域：`curl -sk --noproxy '*' -k --http1.1`（走本机/平台代理常见 403/502/000 假阴性）；串行 pacing ≥2s。
- 依赖 python3 + pycryptodome 做本地 3DES-ECB 解密。

## 判据（三条同时成立才算命中）
1) 不带 `Authorization` 请求，返回 HTTP 200 且 `{"verify":{"sign":"success"}}`（不是 401/403，也不是空 data）；
2) `data` 用前端 bundle 里硬编码的 3DES-ECB 密钥可解，解出 `recharge.channels[]` / `payouts` / `limits` 等运行时配置；
3) `channels[].config_json` 用同一把密钥**再解一次**，同时含 `baseUrl` + `appId` + `signKey` + `notifyPayUrl` 四要素。

## 请求样例
```
GET /open/v2/site/runtimeConfig?gameTableId=<租户号>&domainUrl=<任意值> HTTP/1.1
Host: <api 域>
accept: application/json, text/plain, */*
（无 Authorization / 无 Cookie）
```
响应：
```json
{"verify":{"sign":"success","desc":"Operation successful"},"data":"<3DES-ECB 密文>"}
```

解密链：
```
data        --3DES-ECB(key=前端常量)--> {"recharge":{"channels":[{"channel_code":"AllOnePay","channel_id":33,"config_json":"<密文>"}]}, "payouts":{...}}
config_json --3DES-ECB(同一把 key)--> {"baseUrl":"https://<支付商>/api","appId":"appid_xxx","signKey":"<REDACTED>","notifyPayUrl":"/notify/allonepay/payNotify"}
```

密钥定位（**必须现取，随构建轮换，不要抄历史值**）：
```bash
curl -sk --noproxy '*' "https://<api或主站域>/" -o idx.html
grep -oE 'assets/js/[A-Za-z0-9_.-]+\.js' idx.html | sort -u   # 逐个下载
grep -aoE '(TripleDES|3des|DES|ECB)[^;]{0,160}' js/*.js | head -20
# 典型：CryptoJS.TripleDES.decrypt(cipher, Utf8.parse("<24~32B ASCII>"), {mode:ECB, padding:Pkcs7})
```

## 核心缺陷：租户选择权在客户端
- 匿名时 `gameTableId` 就是租户凭据：改数字即换运营方，逐个枚举可把同一后端上所有租户铺出来。
- **`gameTableId` 优先于 `domainUrl`**：传 `gameTableId=<A>` 配 `domainUrl=<不存在的域>`，仍返回 A 的配置 ⇒ 无法用域名白名单兜底。
- 反向对照（必做，用来排除「端点本来就公开」）：
  - 带自有会员 token + `gameTableId=<本租户>` → 200；
  - 带同一 token + `gameTableId=<他租户>` → 200 但 `{"verify":{"sign":"5001","desc":"Request parameter validation failed"}}`、`data:null`。
  ⇒ 同一端点两套租户解析逻辑，匿名分支未做绑定 = 实现不一致。

## 失败时的常见原因
1. **打错域**：打静态站前端域（S3/CloudFront）→ 404/HTML，不是 API；必须打 API 域。
2. **多带了 Authorization**：哪怕是自己账号的 token，也会把租户锁死、越权 gameTableId 回 5001，从而误判「不可跨租户」。
3. **密钥抄历史值**：前端 3DES 密钥随构建轮换，必须现场从 bundle 提取；解不出先怀疑密钥。
4. **只解一层**：`config_json` 是嵌套密文，必须再解一次；只解外层只会看到 channel_code。
5. **拿到 5001 就收工**：`5001[domainUrl]` 是缺 domainUrl 参数，换带合法 domainUrl 的租户号重试。
6. **代理污染**：未加 `--noproxy '*'` 时常见 000/403/502，全部结论作废。

## 影响边界（不要放大）
- 本条只证「配置与验签密钥泄露 + 跨租户读取」，属 medium 信息泄露/越权读。
- **不等于可伪造入金**：要主张资金影响，必须另外逐条验证回调端点是否校验来源、订单状态机是否要求本地 pending 单、金额是否以本地订单为准，并留存余额变化与提现可用状态回执。
- `signKey` 属凭据，入库/汇报一律 `<REDACTED>`；不复用他人会话、不向支付商域发请求。