# 负面情报：113 不可用 XFF 穿

## 结论
生产 casino-api 的 `POST /api/center/nootp/register` 返回 `{"result":113,"info":"Too many requests, please try again one hour later."}` 时，**不要**尝试用下列手段绕过——已逐项实测全部无效（回包逐字节相同）：

| 变体 | 结果 |
|---|---|
| 无 XFF 基线（合法体） | 113 |
| X-Forwarded-For: 10.11.12.13 / 172.16.20.30 / 192.168.55.66 / 203.0.113.77 / 198.51.100.9 | 113 ×5 |
| X-Real-IP: 192.0.2.55 | 113 |
| True-Client-IP: 192.0.2.56 | 113 |
| CF-Connecting-IP: 192.0.2.57 | 113 |
| mirror vhost casino-api.betsure.com（±XFF） | 113 |
| 换真实出口 IP（平台代理池出口 45.236.135.61，直连出口 84.32.22.120） | 113 |
| 换账号（全新测试号 254711122246，独立 sign/udid/gaid） | 113 |
| GA 边缘 75.2.6.166 + Host | 113 |

## 两个必需对照（防止误判）
1. **头确实到后端**：`GET https://bet-api.bangbet.com/api/bet/country` 带 `X-Forwarded-For: 203.0.113.77` → `{"casinoIp":"203.0.113.77","ips":{"X-Forwarded-For":"203.0.113.77, <real>, 10.10.2.227"}}`。所以 113 不是"头被边缘丢掉"。
2. **非全站封禁**：同出口 IP 上 `POST /api/center/login` → `{"result":1005,"info":"Phone number not registered."}`。所以 113 是该端点专属规则。

## 旁证：sms/code 也不按 XFF
- `{"account":"<未注册测试号>","verityCodeType":2}` → `1005`（生产按注册状态门控；uat 同场景为 result:1）。
- `verityCodeType=1` → `1015 You have sent too many verification codes today`；换 XFF / X-Real-IP 回包不变 ⇒ 按号日配额/冷却不以 XFF 为键。

## 何时值得再试
113 在两个不同源 IP、两个 vhost 上完全一致，更像端点级全局闸门而非 per-client 计数。只有在 **一小时窗口之外**，或对**独立部署的同族网关**（dev/cert/staging、betsure 其他 ELB）重试，才可能判定"生产是否免 OTP 建号"。不要在同一出口反复试——只会加深封禁窗口。