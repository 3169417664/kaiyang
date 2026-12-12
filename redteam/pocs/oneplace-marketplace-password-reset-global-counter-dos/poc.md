# OnePlace marketplace-api 密码重置：部署级全局计数器 → 低成本全站可用性 DoS

## 0. 一句话

`POST /app/api/v1/auth/request-password-reset` 的限流不在 Cloudflare、不在边缘、也不按邮箱或出口 IP 分桶，而是源站应用层的**单部署全局计数器**：任意未认证调用方（只需客户端硬编码的 `X-API-Key`）连发 3~4 发即可打满，随后**全平台所有用户**的密码找回同时 429，且窗口 &gt;44 分钟不恢复。

## 1. 前置条件

- 目标 `marketplace-api.<平台域>` 443 可达（Cloudflare 前置）。
- `X-API-Key`：移动端客户端硬编码、公开可取（**真实值不入库，用 &lt;REDACTED_CLIENT_API_KEY&gt;**）。
- 无需账号、无需有效邮箱。
- 两条等价信道，用于证明限流层位：
  - 经 CF：正常解析域名；
  - 绕 CF 直连源站：`--resolve marketplace-api.<平台域>:443:<ORIGIN_IP>`。
- 测"换 IP 是否有效"必须用**出口可切换的代理池**（单机直连无法改变源 IP，会得到假阴性）。

## 2. 基线请求

```bash
API=https://marketplace-api.<平台域>
K='<REDACTED_CLIENT_API_KEY>'
BODY='{"email":"<probe@example.com>","verificationMethod":"EMAIL","deviceInfo":"probe-<rand>"}'

curl -sS -k --noproxy '*' \
  -X POST "$API/app/api/v1/auth/request-password-reset" \
  -H 'Content-Type: application/json' \
  -H "X-API-Key: $K" \
  -H 'User-Agent: Dart/3.10 (dart:io)' \
  -d "$BODY" -w '\n[%{http_code} %{size_download}B]\n'
```

未打满时的正控：`200 / ~212B / PASSWORD_RESET_CODE_SENT`。

## 3. 打满后（主判据）

```json
HTTP 429 / 234B
{"code":"429","reason":"PASSWORD_RESET_RATE_LIMIT","status":"Reset Request Limit Exceeded",
 "message":"Too many password reset requests. Please wait before requesting again.","success":false}
```

重复 3~4 发（间隔 4~6s，可同时混用两条信道）即进入此态。

## 4. 判定「全局计数器」的四条对照（缺一不可）

| 对照 | 操作 | 期望（若 per-email/per-IP） | 实测 |
|---|---|---|---|
| 账号存在性 | 换一个**从未注册**的邮箱 | 200 或 404 分支 | **429 / 234B / 同 md5** ⇒ 计数先于账号判断 |
| 出口 IP | 换平台代理池出口后重发 | 200 | **429** ⇒ 非 per-IP |
| 边缘 vs 源站 | 同秒 `--resolve` 直连源站 + 经 CF 各一发 | 至少一侧 200 | **两路均 429**（remote_ip 分别为源站 IP / CF IPv6）⇒ 非 CF 层 |
| 恢复窗口 | 等 &gt;44 分钟重发 | 1 分钟内恢复 | **仍 429** ⇒ 窗口长、与请求数非线性 |

实测时间线：21:02:45 起首次 429（此前 21:02:17–21:02:41 成功拿到 4 发 200）→ 21:46:37 仍 429，期间累计请求仅约 10 余发，deviceInfo 每发都换仍被计数（deviceInfo 不是隔离维度）。

## 5. 判据速查

- 429 出现在**不存在的邮箱**上 ⇒ 全局计数，而非账号维度。
- 换出口 IP 仍 429 ⇒ 不是 IP 维度。
- 源站直连与 CF 边缘同秒同为 429 ⇒ 不是边缘层。
- 窗口 &gt;44 分钟 ⇒ 一旦被打满，全站用户长时间无法自助找回密码。

## 6. 失败时的常见原因（易误判为"不成立"）

1. **只测一条信道**：不做「--resolve 直连源站 vs 经 CF」同秒对照，就无法排除边缘层限流。
2. **用本机直连去测"换 IP"**：出口没变，自然仍 429，会误判成 per-IP；必须用可切换出口的代理池。
3. **用已注册邮箱反复打**：无法区分"账号存在性判断在前"还是"per-email 限流"；必须补一发不存在的邮箱。
4. **UA/头不完整**：缺少 `X-API-Key` 或 `Content-Type` 会落到别的分支（401/400），不是限流判据。
5. **等待时间不足**：窗口远长于常规（&gt;44 分钟），短等 1~5 分钟看到 429 不代表永久封禁，也不代表限流按分钟恢复。

## 7. 影响边界（不要扩大）

- 属可用性 / 业务逻辑缺陷：不造成数据泄露、不造成账号接管。
- 重置码本身为 SecureRandom 类不可预测（同任务已定性），因此本 DoS 不构成接管链的一环。
- 未测试是否需要同一设备指纹才计数；实测每发换 `deviceInfo` 仍被计数，说明 deviceInfo 不是隔离维度。
- 与同任务已确认的 410 SERVICE_SUSPENDED 并存：停服期 reset/login 相关写面仍存活，该 DoS 的实际影响被放大（用户既不能下单也不能自助找回密码）。

## 8. 证伪条件

出现以下任一即推翻本条：① 不存在的邮箱返回非 429（200/404）；② 换新出口 IP 后立即恢复 200；③ 429 在 1 分钟内自动恢复。本轮三者均未出现。

## 9. 处置建议

- 限流键改为 `(账号标识 / email 规范化值, 源 IP, 设备指纹)` 的组合维度，并加全局配额的可观测性与熔断降级；
- 不要把「全站单计数器」用于面向公众的认证写接口；
- 对同一 IP 的 429 响应保留差异化提示，避免把单点滥用放大成全站不可用。