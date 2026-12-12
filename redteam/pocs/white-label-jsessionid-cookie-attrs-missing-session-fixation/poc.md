# 会话 Cookie 属性缺失 + 会话固定三维证否（Spring / JSESSIONID）

> 目标形态：白标博彩站群 H5，Spring 后端 `/tools/_ajax/*` JSON API，边缘有 silent_xdp PoW 挑战（`__waf_hv` cookie，绑定出口 IP）。站点标识头 `x-site-id: 1432`。
> 结论口径：**Set-Cookie 缺 Secure/SameSite 是事实，但会话劫持/会话固定不可利用** → 只记 low 级配置加固缺口。

## 一、前置条件

1. 能访问目标 `https://<host>:8443`。
2. 能解边缘 silent_xdp PoW：`GET /` 取 challenge cfg → 解 `md5-target-v1`（`pow_target=65535`）→ `POST /.well-assets/__waf_human_verify` 取 `__waf_hv`。该 cookie 绑定出口 IP，换 IP 需重解。
3. 请求头 `Content-Type: application/json`，body 严格按前端契约（多数端点 `{}` 即可）。

## 二、属性观测（可复现）

对 5 个签发端点各打 6 轮冷启动（每轮丢弃旧 cookie）：`randImage` / `engNumRandomImage` / `captchaGet` / `captcha` / `getSiteInitData`。

```http
POST /tools/_ajax/randImage/ HTTP/1.1
Host: <host>:8443
Content-Type: application/json
Cookie: __waf_hv=<PoW token>

{}
```

期望（30/30 一致）：

```http
HTTP/1.1 200 OK
Set-Cookie: JSESSIONID=<32 位大写 hex>; Path=/; HttpOnly
```

判据：**无 `Secure`、无 `SameSite`、无 `Domain`、无 `Max-Age`**。
（另一组 `POST /tools/_ajax/captchaGet/` body `{"position":"login"}` 同形。）

## 三、会话固定：三发证否

| # | 提交的 Cookie | 期望 | 实测 |
|---|---|---|---|
| 1 | 伪造全 A 32hex | 不采信 | 200 + 下发全新 JSESSIONID |
| 2 | 自选固定值 `0F1E2D3C4B5A69788796A5B4C3D2E1F0` | 不回显不采纳 | 200 + 下发全新 ID |
| 3 | 小写形态同值 | 大小写敏感 | 200 + 下发全新 ID |
| 4 | 复用自身有效 ID（对照） | 被接受 | 无新 Set-Cookie（正常语义） |

> 注：原始日志中部分 ID 串被水印串污染，真实形态统一为 32 位大写十六进制。

判据：**只要服务端在收到客户端自选 ID 时另发新 ID，会话固定即不成立**，不要因为「ID 可被提交」就报漏洞。

## 四、URL 重写会话跟踪：不可用

```http
POST /tools/_ajax/randImage/;jsessionid=<SID> HTTP/1.1
Host: <host>:8443
Content-Type: application/json
Cookie: __waf_hv=<PoW token>

{}
```

期望：`HTTP/1.1 502 Bad Gateway` / 418B（路径变体被拒）。
`POST /tools/_ajax/captchaGet/;jsessionid=<SID>` 同形态同结果。
`?jsessionid=<SID>` 查询串形态 → 被忽略并下发全新 SID。

## 五、签发强度（反证不可利用）

- 30/30 冷启动 ID 互不相同；全量 839 个唯一值。
- nibble 频数卡方 19.3（15 df，p=0.05 临界 25.0）。
- 32 个位置逐位熵：min 3.978 / avg 3.988 / max 3.995（上限 4.000 bit）⇒ 128 位 CSPRNG 级随机。
- 无 UUID v4 版本位/变体位偏置；按时间序无单调、无时间相关。
- 839 次抽样在 2^128 空间期望碰撞 1.03e-33；实测重复值全部是同一会话在日志中重复出现，非生成碰撞。

## 六、影响与边界（严格）

- 缺 `Secure`：若同站存在任何明文 HTTP 落地页，会话 ID 可能被嗅探。本目标 80/443 默认 vhost 530 不路由该 site，现网未见可用明文入口。
- 缺 `SameSite`：跨站请求默认可能携带会话 cookie。现网未见可利用的跨站写面。
- **未发现任一可实际利用路径 ⇒ 按 low 记录配置加固缺口，不声称会话劫持或会话固定。**

## 七、证伪条件（任一成立则本结论作废）

1. `Set-Cookie` 出现 `Secure` 或 `SameSite`；
2. 服务端回显/采纳客户端自选 `JSESSIONID`；
3. 同一 ID 可跨签发端点或跨用户身份复用。

## 八、失败常见原因

| 现象 | 原因 |
|---|---|
| 全站 404 边缘壳 / 418B | 没过 silent_xdp PoW，`__waf_hv` 缺失或与出口 IP 不匹配 |
| 200 但 body 是 SPA HTML | 打到了 SPA 路由而非 `/tools/_ajax/*` JSON 端点 |
| 拿到 Set-Cookie 但判定不了 | 只看了 ID，没看 `Path/HttpOnly` 之外的属性；必须打印完整头 |

## 九、复用价值

以后遇到「JSESSIONID / PHPSESSID 缺 Secure+SameSite」的扫描器告警，按第三节三发即可快速区分「真会话固定」与「纯配置缺口」，避免把 low 加固项报成 medium/high。