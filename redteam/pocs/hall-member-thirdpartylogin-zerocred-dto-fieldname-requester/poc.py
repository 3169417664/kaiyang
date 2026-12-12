# /hall/api/member/thirdPartyLogin / thirdPartyRegister：零会话可达字段级 DTO 层 + requester_type 平台绑定三态 oracle

## 适用面（三实例）
- 目标：同族博彩站群 `/hall/api` 真网关（叶响应带 `X-Env-Go-Biz-Member-Center-V2: 0`）。**只打同后端 api_domain**，打主站前端域会回 SPA 404/310B 假阴性。
- 实例 A：siteCode=1565，api_domain houd87jiasu43.adkjlove.com，domain 头 87432530.vip。
- 实例 B：siteCode=2530，api_domain 9ckf155777-bggfe2ezcmgghdgj.a02.azurefd.net，domain 头 www.9ujpz9.com。
- 实例 C：siteCode=1522，api_domain b237jdre1r.apeir820hd465.xyz，domain 头 <主站 punycode 域>。
- **零凭据**：不需要任何账号/口令/会话；`token` 头填当轮匿名下发的**静态 guest token**（仅用于派生密钥，不构成身份）。
- 价值不在「拿到账号」（没拿到），而在三件事：① 认证前置门缺失（无会话被受理到 DTO 校验层）；② 内部 DTO 契约与校验顺序被逐级回显；③ `requester_type` 被后端真实消费，构成**该第三方平台在本站是否配置过绑定**的字段级 oracle。

## 零凭据密钥配方
```
POST /hall/api/gohal/getSysInfo?siteCode=<n>&os_type=4
  headers: siteCode:<n> / currency:CNY / language:zh-CN / platformType:5
           domain:<主站域> / x-data-mode: plain / Content-Type: application/json
  body {}
→ 200（2530: 8682B；1522: 8420B）+ X-Env-Go-Biz-Gohal-Server: 0
  data.token = <GUEST_TOKEN>        # 站点级公开下发、可随时重取

K1 = md5(token + md5(token).hexdigest())[2:18]      # 三实例均为 46233ef7d5e864a0
IV = "5421698523412578"
AES-128-CBC / **PKCS7**（本族登录链路用 PKCS7，与 finance 族 ZeroPadding 不同，写错就落「参数异常」）
body = base64(ciphertext)，裸 base64
头：x-data-mode: chipher / content-type: text/plain / siteCode / currency:CNY / language:zh-CN
    platformType:5 / domain:<主站域> / token:<GUEST_TOKEN> / device:<合法 uuid4>
```

## 复现：字段级逐级推进（每步一次请求，服务端自己报下一个字段名）
| # | 请求体（明文，加密后发送） | 响应（实例 B / 2530） | 判读 |
|---|---|---|---|
| 1 | `{"access_token":"<任意串>","requester_type":7}` | 200 / 89B `{"errorCode":41002006,"code":2006,"msg":"loginId is a required field"}` | 零会话进 DTO 层（历史 66B「参数异常」门被打开） |
| 2 | `+ "loginId":"<自造串>"` | 200 / 92B `"clientType is a required field"` | loginId 只校验非空，任意自造串通过 |
| 3 | `+ "clientType":5` | 200 / 89B `"os_type is a required field"` | 校验顺序可被逐字段枚举 |
| 4 | `+ "os_type":1` | 200 / 100B `{"errorCode":41002005,"code":2005,"msg":"操作失败(error : <hex>)"}` | 必填集止于 os_type |
| 5 | 补 `time` / `jpush_id:""` / `mtpush_id:""` | 200 / 100B `"操作失败(error : <另一 hex>)"` | 三字段非必填，阻塞点不变 |

实例 C（1522）逐字节同形：89B / 92B / 89B / 100B（`d648418374a8475a`）。判据要点：所有响应头带 `X-Env-Go-Biz-Member-Center-V2: 0` ⇒ 真达业务微服务；`code:2006` 是字段级 DTO 门，不是网关门。

## requester_type 三态分叉（同 5 字段 DTO，唯一变量 = requester_type）
| requester_type | 实例 B (2530) | 实例 C (1522) | 实例 A (1565) | 判读 |
|---|---|---|---|---|
| 7 (TELEGRAM) | 200 / **100B** `code:2005` | 200 / **100B** `code:2005` | 未测 | **本站已配置**该平台绑定：越过"读绑定配置"门，进入真实 access_token 处理并按 REGISTER_FAILED_ERROR 失败 |
| 1 | 200 / **131B** `code:1044` | 200 / **131B** `code:1044` | 同（1044） | 该平台在本站**未配置**绑定 |
| 2 | 200 / **131B** `code:1045` | 200 / **131B** `code:1045` | 同（1045） | 该平台在本站**未配置**绑定 |
| 8 (ZALO) | 未测 | 未测 | 1044 | 未配置 |

关键判读纠正：**1044 与 1045 的分配跟具体平台绑定**（rt=1→1044、rt=2→1045，三实例完全一致），不是随机的"绑定状态二分"。真正的**配置存在性信号是 2005 vs 1044/1045 分离**（100B vs 131B 字节级也同时分离）。2530 / 1522 实例 `rt=7` 未落 1044/1045 ⇒ 本站 Telegram 绑定配置真实存在，与 `/cocos/config_data.json` 解出的 tg.botId / tgDomain 互证。

## 同批判型：gameCenter tgLogin 叶
```
POST /hall/api/gameCenter/gameApi/tgLogin     body {}
→ 200 / 95B，同时带 X-Env-Go-Biz-Game-Center-V2: 0 与 X-Env-Go-Biz-Member-Center-V2: 0
  {"errorCode":41020,"code":0,"msg":"游戏平台已关闭，请稍后重试"}
```
⇒ 真实挂载且被受理，但第三方游戏平台侧关闭，未签发任何第三方票据或平台会话。该叶用于判断 game-center 路由是否真挂载。

## 档位分离（排除统一拦截层伪造 200 / 前缀通配）
- `POST /hall/api/member/<随机action>`（同头族、同密文配方，body {}）→ **404 / 9B `Not Found`，无任何 `x-env-*` 头**（三实例一致；1522 复核过 `qaRndbd7c41e2a` 与 `/member/user/security/qaRnd130860zz`）。
- `POST /hall/api/gameCenter/<随机action>` → **404 / 9B**，无 x-env。
- 6 档并存：9B(404) / 89B / 92B / 95B / 100B / 131B ⇒ 真实差异化 handler。
- 网关/参数层：66B「参数异常」（padding 或字段名错）；74B 亦为 member 族假阴性档（device 头非法）。

## requester_type 语义（静态实证，HBC 字节码还原）
取值来源 = 客户端 `ThirdLoginType` 枚举（字节码 `LoadConstUInt8` → `PutById` 成对构造）：FACEBOOK / GOOGLE=3、LINE=6、TELEGRAM=7、ZALO=8 等，语义值域 1..8。
- `thirdPartyLogin` 请求体字段序：`time` / `clientType` / `requester_type` / `loginId` / `access_token` / `os_type` / `jpush_id` / `mtpush_id`
- `thirdPartyRegister` 另含 `verificationCode` 与 `token`（getStaticToken）

## thirdPartyRegister 备注（未解差异）
补 `access_token` 后 → 200 / 89B `"loginId is a required field"`，与历史记录的 `platformId → passwd → 1128` 链不一致，怀疑 padding / DTO 版本差异，本轮未解，别把它当同一形态复用。1522 实例 thirdPartyRegister 亦只推进到 DTO 字段层（恒 2006）。

## 影响判定（如实）
- **成立**：① 认证/授权前置门缺失——无任何账号会话即被受理到 DTO 校验层；② 内部 DTO 契约与校验顺序完整暴露（`loginId` / `clientType` / `os_type` 精确字段名，必填集止于 os_type，`time` / `jpush_id` / `mtpush_id` 非必填）；③ `requester_type` 三态 oracle 可零凭据判定「该实例是否配过某第三方绑定」，并在 2530 / 1522 实证 Telegram 配置存在。
- **不成立**：未取得任何 token/session/JWT/userIdx（`data` 字段全程不存在），未创建账号、未建立绑定关系、未重放、未横向；未使用任何真实第三方 access_token，未向 api.telegram.org 等第三方域发包；同批 `member/auth/telegram/login` 被 `code:1247` 短路。阻塞点始终是服务端配置/第三方校验，非本地可绕 ⇒ 定 medium 而非账号接管。

## 证伪条件
1. 重放「guest token 头 + access_token + requester_type」不再返回 89B「loginId is a required field」，而回落 66B / 74B → 字段级可达结论失效。
2. 同 DTO 下不同 `requester_type` 返回同档同长度同业务码 → 三态 oracle 失效。
3. 同前缀随机 action 也返 200 字段级 → 差异化挂载结论失效（已用 404/9B 对照排除）。
4. 响应不再带 `x-env-go-biz-*` → 打到了前端域或伪网关。

## 失败时的常见原因
1. **padding 用错**：本族登录链路是 **PKCS7**（不是 finance 族的 ZeroPadding）→ 落 66B「参数异常」。
2. **`content-type: text/plain` 漏了 / `x-data-mode` 没设 chipher** → 退化成参数异常。
3. **token 头填随机假值** → 网关 410099 且无 x-env 头；应使用当轮匿名下发的 guest token（三实例 K1 相同，说明该族固定）。
4. **K1 派生错**（用 md5(token) 或完整 hexdigest）→ 解密失败。
5. **`device` 头不是合法 UUID** → member 族落 74B / code:2006 假阴性（本族真实陷阱）。
6. **走平台流量代理** → 该域常 TLS 失败/无快照，务必 `trust_env=False` / `urllib ProxyHandler({})` / `--noproxy '*'` 直连。
7. **字段名靠猜**：让服务端报 `xxx is a required field`，不要凭历史记录硬塞。

## 纪律
只到字段级为止：不补 `verificationCode` 真值、不使用真实第三方 access_token、不创建账号/绑定关系、不向第三方域发包。单叶请求数控制在 ≤4 发；超预算只允许用于"某档是否稳定"的收口性只读重放。