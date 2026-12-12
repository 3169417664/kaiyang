# eudemons V3 分发器加密门（10299）位置解析差异绕过

## 现象
- body 出现明文 type-1 参数名（如 password）→ 网关返回 10299 + EncryptVersionData（4640B）。
- 同一业务/参数移到 query，并携带任意 EncryptionVersion → 返回旧业务层 20102（267B，含 HostDomain/Token/TicketCount，CooperatorID 恒 100），不出现 10299。
- 旧层确实执行 query 里的业务：usernamecheck（info=admin）返回 "4"。

## 根因
1. 网关（openresty/lua + ND 层）解析 POST form，据 body 决定加密门；body 重复键直接 500（lua 表值）。
2. ASP.NET 分发器用 Request["Business"]/["Action"]，QueryString 优先于 Form；query 重复键被 ASP.NET 逗号连接（999 回显 "common,usernamecheck"）。
3. 请求带 EncryptionVersion 时被转发到无加密门的旧 ASP.NET 业务层。

## 判据
- 三态：body 敏感参数 → 10299；query 同载荷 + EV → 20102 旧层；query usernamecheck + EV → "4"。

## 限制
- 旧层 CooperatorID 恒 100（与正常分支按 host 100/102/106 不同），仅在 common/usernamecheck 等已注册业务上验证；login、myticket 等回 999。
- service.eudemons.com 同请求 500/1141B（配置漂移）。

## 来源
task#13，2026-11-10，finding#577 / fact#26980，工作目录 /opt/artex/data/tasks/13/i26879，curl 经平台 mitmproxy，直连 47.90.173.66:443，匿名只读约 58 次请求、≥3s 间隔。