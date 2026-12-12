# 1win 移动网关配置面匿名暴露（info-leak，medium）

## 0. 本条与既有条目的关系（别当成重复）

同一目标已入库 **29579**，记录的是 `/mobile-gateway/games/resolve/v1`（无 `/api`）与 `/api/mobile-gateway/games/resolve/v1` 的**业务动作面**：空 body 400 回吐 DTO 字段、补参 200 自报 `queueName: MOBILE-GATEWAY`。

本条是**同一预路由豁免前缀（小写 `/api/mobile-gateway`）下的另一类端点：只读配置面**，泄露内容与利用点完全不同（备用域名清单 / 客户端业务配置），两条可串联使用：
1. 先用 29579 确认前缀确实被边缘豁免（能到应用层）；
2. 再用本条直接取域名清单与配置，扩线到此前未覆盖的基础设施。

## 1. 前置条件

- 目标站点公网可达；**零账号 / 零 Cookie / 零 Authorization / 无 `h` 参数 / 无 Token**。
- `curl --noproxy '*'` **必须**——本机或平台 mitm 代理会改写/吞掉响应，这是该类目标第一号假阴性来源。
- 两条信道任选，建议都跑：
  - IPv6 干净链路：`--resolve 1win.com:443:[2606:4700::6810:85e5]`（IPv4 出口若被 IP 级硬封，会拿到 403 + 十几字节 + `x-cut-me-mick`）
  - 源站直连：`--resolve 1win.com:443:82.198.43.15` 且 `-k`（证书不匹配；响应头 `server: Oneresty`、无 `cf-ray`）
- 串行 ≤1.2 req/s，全程只读。

## 2. 路由名怎么来的（可迁移的方法，不是猜路径）

官方 APK `tech.onewin.mobile` 2.18.0 解包，`lib/arm64-v8a/libapp.so` 常量池含 120 条 `MOBILE-GATEWAY:<method>` 逻辑方法名，以及裸字面量 `mobile-gateway/games/resolve/v1`。

实测映射规则：
> 取方法名末尾的 `-vN` 提到路径前作为版本段，其余部分去掉连字符转 lowerCamelCase →
> `/api/mobile-gateway/vN/<camelName>`

- 正例（全部命中）：`mobileConfig` → `/v1/mobileConfig`；`fallbackDomains` → `/v2/fallbackDomains`；`authorizationLogin` → `/v2/authorizationLogin`（400）；`menuConfig` → `/v5/menuConfig`（400）；`phoneVerify` → `/v1/phoneVerify`（401）；`balance` → `/v3/balance`（401）。
- 反例（均 404|9 `text/plain` `Not Found`）：`/v1-mobileConfig`、`/v1-user`、`/v2/authorization-login`、`/v2/authorization/login`、`/v1/phone-verify`、`/v1/notifications/getCdpAuthToken`。

⇒ 拿到同类 App（RN/Flutter/原生）时，先扒 so/JS 里的方法名常量，再套这条规则批量出路径，比目录爆破高效得多。

## 3. 主判据：/v2/fallbackDomains（一条命令定生死）

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'
R="--resolve 1win.com:443:[2606:4700::6810:85e5]"

curl -6 -sS --noproxy '*' -A "$UA" $R \
  "https://1win.com/api/mobile-gateway/v2/fallbackDomains" \
  -w '\n[%{http_code}|%{size_download}]\n'
```

实测回显（200|379，响应头 `content-type: application/json`、`x-trace-id: <per-request>`）：

```json
{
  "mainHosts": ["vpyewihe.com","agjlyipz.com","lrdmezbo.com","fghiarzk.com","csuxadmp.com",
                "cvpntliz.com","jazkksnw.com","ncsitrjx.com","ouctyqdj.com","gtoaqifp.com"],
  "paymentHosts": ["paywidget.pro"],
  "bettingHosts": ["<digit...  截断，响应共 379B>"]
}
```

判据：
- `200` + JSON 里出现 `mainHosts` / `paymentHosts` / `bettingHosts` 三个键 ⇒ 命中。
- `mainHosts` 为 10 个**互不相同的裸根域**（不是同一域的子域）⇒ 是备用主站清单，可直接作为扩线目标（这些域名此前资产测绘未覆盖）。
- 该响应**不带任何 307 跳转**，与站点主路由 `307 → /<locale>/...` 的 SPA 兜底有本质区别。

## 4. 交叉验证：/v1/mobileConfig（同规则下配置面亦匿名可读）

```bash
curl -6 -sS --noproxy '*' -A "$UA" $R \
  "https://1win.com/api/mobile-gateway/v1/mobileConfig" \
  -w '\n[%{http_code}|%{size_download}]\n'
```

实测 200|6251，键包含：
- `casinoShowCaseConfigV2`（赌场展示位配置）
- `externalLinkConfig`（外链域名白名单：t.me、instagram.com、vk.com、youtube.com 等）
- `fortune.wheel`（幸运轮奖项配置）
- `oneWinTokenConfig`：`{"saleState":"claim","priceUpdateIntervalMs":10000}`（代币售卖状态与价格刷新间隔）

价值：① 证明上面的 200 不是单点偶然命中（同一映射规则下两个端点都出数据）；② 外链白名单/奖项配置属于运营侧信息，可用于后续钓鱼面与业务逻辑分析。

## 5. 阴性对照（必须做，否则会把"全前缀无鉴权"写错）

```bash
for p in /v1/user /v1/phoneVerify /v1/phoneConfirm /v3/balance; do
  printf '%-20s ' "$p"
  curl -6 -sS --noproxy '*' -A "$UA" $R "https://1win.com/api/mobile-gateway$p" \
    -w ' [%{http_code}|%{size_download}]\n'
done
```

实测四条**全部 401|42**：

```json
{"error":{"message":"Permission denied."}}
```

⇒ 该前缀上确实有鉴权中间件在跑，问题只出在**少数配置类端点被显式排除在鉴权之外**（预路由豁免 + 配置面免鉴权），不是整段裸奔。写报告时务必这样表述，否则会被复核打回。

另需做"路径形态"对照：错拼形态（`/v1-mobileConfig`、`/v2/authorization-login`）应回 `404|9 text/plain Not Found`，说明 404 与 200/400/401 的区分是可靠的，不是被 SPA 兜底污染。

## 6. 影响判定（按证据分级，别夸大）

- ✅ 已证实：匿名可读**备用主站域名清单（10 个）+ 支付域名（paywidget.pro）+ 投注备用域**与**客户端业务配置**（外链白名单、幸运轮、代币售卖配置）。
- ✅ 已证实：该前缀**绕过站点地区 hard_block**（同站其它路径 307→`/fr-CI`），直达 NestJS 应用层。
- ✅ 已证实：同一套路径推导规则对 6 个以上方法稳定复现（正例/反例清晰）。
- ⚠️ 未证明：未取得任何用户数据、会话或写能力（`/v1/user`、`/v3/balance`、`phoneVerify`、`phoneConfirm` 均 401）。
- ⚠️ 未证明：`fallbackDomains` 只做了多次稳定命中，未对全部 120 个方法名做穷举。

定级 medium：泄露内容是客户端本就需要下发的配置与域名（单看敏感性中等），但 10 个 mainHosts 是全新的基础设施入口，扩线价值高。

## 7. 证伪条件

若 `/api/mobile-gateway/v2/fallbackDomains` 在零 Cookie / 零 Authorization 下返回 401 / 403 / 404（而非 200 + 域名 JSON），或返回的是 307→`/<locale>/...` 的 SPA 跳转，则本条不成立。

## 8. 失败时的常见原因（按发生频率）

1. **走了代理**：没加 `--noproxy '*'` → 000 / TLS EOF / 响应被改写，全阴性。第一名。
2. **用了大写前缀**：`/api/MOBILE-GATEWAY/...` 一定 307 → `/fr-CI/...`（SPA 主路由）；必须小写 `/api/mobile-gateway/...`。
3. **IPv4 出口被 IP 级硬封**：403 + 十几字节 / `x-cut-me-mick`，不是本条失败；换 IPv6 `--resolve` 或源站直连 + `-k`。
4. **路径拼错**：把版本段留在末尾（`v1-mobileConfig`）或保留连字符（`authorization-login`）都会 404。规则是「`-vN` 提前 + 其余转 lowerCamelCase」。
5. **只看 401 就放弃**：401 是同前缀正常端点（user/balance/phoneVerify）的表现，配置类端点才 200；两者共存正是本条的判据结构。

## 9. 附注（不作为本条主张）

同前缀会话相关端点确实按预期拦人：`/v1/notificationsGetCdpAuthToken` 匿名 → 401|42，带有效会话 → 200 下发 ES256 JWT（payload 含 tenantId/sub），无效 token → 400 `credentials.tokenInvalid`，`sub` 严格等于会话归属 userId，未见客户端可控。仅供参考，不影响本条结论。