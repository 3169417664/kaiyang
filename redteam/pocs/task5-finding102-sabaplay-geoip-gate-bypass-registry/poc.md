# task#5 / finding_id=102 结论登记

- **结论**：SabaPlay 地域访问控制（GeoIP 闸门）可被 `X-Forwarded-For` 伪造绕过，并伴随后端异常信息泄露。
- **verdict**：verified（finding_checks）/ **status**：confirmed / **severity**：medium
- **类别**：auth-bypass
- **资产**：`https://www.sabaplay888.com`、`https://sabaplay.splaystaging.com`（生产 + 预发同构）
- **入口**：`/en`；只读 API `/api/v2/OneWorks/GetIpInfo`、`/api/v2/SabaPlayLobby/GetCdnDomain`
- **前提**：无需账号/凭证；XFF 客户端可设。

## 关键事实
1. 闸门判定源 = `X-Forwarded-For`（首值；多值只取第一个）。
2. 解析不出国家（如 `::1`）→ 默认放行。
3. 响应头自曝判定：`x-debug-client-ip` / `x-debug-country-code` / `x-debug-is-blocked`。
4. `--resolve` 直连 AWS 源站 13.215.29.135 被 301 死循环挡住 → 必须走 Cloudflare 边缘 + XFF。
5. 后端 `null` body → 500 未捕获异常，暴露 .NET+Node 混合栈与参数契约（`Payload` / `CustKey`）。

## 影响边界（为何是 medium）
- 被解锁：静态营销页 + 无数据回显的只读接口。
- 未取得：会话、账户、他人数据；Lobby 业务端点仍 401。

## 串联
- 复现脚本 / 完整判据：kb#728
- 通用 XFF 伪造：kb#444
- 同任务族另一条地域围栏绕过（路径穿越而非头伪造）：kb#683