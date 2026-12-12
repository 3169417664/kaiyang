# backcenter 网关三档路由/方法 oracle：404/172B（未注册）vs 200+code:119990000（方法错位）

## 一、用途

零凭据判定某 `action` 在一个 backcenter 前缀下是**未挂载**还是**挂载了但 HTTP method 用错**。
这直接决定后续测试投入：前者直接放弃，后者换 method 即可拿到真实业务文档。

## 二、前置：零凭据 + 解密密钥

```
POST /hall/api/gohal/getSysInfo {}     # 匿名下发，仅用于本地派生 AES 密钥，不是身份凭据
头：x-data-mode: plain / siteCode: <n> / platformType: 5 / currency: CNY / language: zh-CN

→ 200，data.token
k1 = md5(token + md5(token).hexdigest())[2:18]
IV = "5421698523412578"        # 全实例通用常量
算法 = AES-128-CBC / ZeroPadding（先试 PKCS7 unpad，失败再 rstrip \x00），密文 = 响应体裸 base64
```

固定头族：`siteCode` / `domain` / `platformType: 5` / `currency: CNY` / `language: zh-CN`。
**token 头整字段删除**（零凭据）；GET 用 `x-data-mode: plain`，POST 用 `x-data-mode: chipher`
+ body = `base64(AES({\"}\" , k1, IV))`。

## 三、三档判定（核心）

| 档 | 请求形态 | HTTP | 字节 | 解密后 | 含义 |
|---|---|---|---|---|---|
| **①未注册** | `GET /hall/api/lobby/finance/<随机action>` | `404` | **172B** | `{"time":<ts>,"version":"v2.12.0"}` + 0x59 填充 | path 未挂载 |
| **②方法错位** | `POST .../getSiteGuaranteeRule`（该 action 真实为 GET） | `200` | **89B** 明文 或 **172B** 密文 | `{"code":119990000,"msg":"System error","data":null}` | 已挂载、method 不符 |
| **③正确方法** | `GET .../getSiteGuaranteeRule` | `200` | 217B | `code:1` + 真实业务文档 | 正常返回 |

**X-Env 归属头是决定性旁证：**
- ① 与 ② 只带 `X-Env-backcenter-gateway-external: 0`（无 `biz-lobby` / `biz-finance`）
  ⇒ 请求卡在网关层，没有进入业务微服务；
- ③ 带 `biz-lobby`（+ `biz-finance`）⇒ 真正进了业务微服务。

## 四、必须做的正反对照（否则 oracle 不可信）

```bash
B=https://<api_domain>
H=(-H "siteCode: <n>" -H "domain: <主站域>" -H "platformType: 5" \
   -H "currency: CNY" -H "language: zh-CN")

# 0) 解密种子（仅用于本地派生 k1）
curl -sk --noproxy '*' "${H[@]}" -H 'x-data-mode: plain' -H 'Content-Type: application/json' \
     -X POST "$B/hall/api/gohal/getSysInfo" -d '{}'

# 1) 档①：肯定不存在的随机 action
curl -sk --noproxy '*' "${H[@]}" -H 'x-data-mode: plain' \
     "$B/hall/api/lobby/finance/qaRnd<random>"          # → 404 / 172B 空壳

# 2) 档③：已知真实 GET action
curl -sk --noproxy '*' "${H[@]}" -H 'x-data-mode: plain' \
     "$B/hall/api/lobby/finance/getSiteGuaranteeRule"    # → 200 / 217B code:1

# 3) 档②：同一 action 故意用 POST（反向对照）
curl -sk --noproxy '*' "${H[@]}" -H 'x-data-mode: chipher' -H 'Content-Type: text/plain' \
     -X POST "$B/hall/api/lobby/finance/getSiteGuaranteeRule" \
     --data-binary '<base64(AES("{}"))>'                  # → 200 / 89B code:119990000

# 4) 档② 反向：已知真实 POST action 用 GET 打
curl -sk --noproxy '*' "${H[@]}" -H 'x-data-mode: plain' \
     "$B/hall/api/lobby/finance/getBankCurrencyAutoMappingCardNoRule"   # → 200 / 172B 密文 → code:119990000
```

四发全中才算标定成功。

## 五、方法论纠正（本条最大价值）

**`code:119990000 "System error"` 不等于"端点不可用"。**
历史上有大量把该码记成"此 action 不存在/被禁用"的误判 —— 它实际是
**"path 已挂载但 HTTP method 用错"** 的稳定签名。判 `action` 是否存在，
必须比对 ①（404/172B 空壳）而不是看 ②。

## 六、写面判定（同批阴性结论，可省一轮）

该前缀在零凭据下**不存在任何写 action**：

- 12 条写语义候选（`setSiteGuaranteeRule` / `updateSiteGuaranteeRule` / `setGuaranteeRule` /
  `updateSiteGuaranteeConfig` / `setPayFieldOss` / `updatePayFieldOss` / `saveFinanceSetting` /
  `updateFinanceSetting` / `setRechargeConfig` / `setWithdrawConfig` / `updateWithdrawAudit` /
  `setAuditMode`）GET 全部 `404/172B`；
- 其中 3 条改 POST + 密文空体仍 `404/172B`；
- 静态侧：APK 全字符串表 + `hbc_disasm` 中 `lobby/finance` 前缀仅 5 条常量且**全为 `get*`**；
  chunk 内的 `setFinanceSetting/setCouponSetting/setClubSetting` 是前端 Pinia store 的**本地 setter**
  （与 state 成对），不是 HTTP action。

⇒ "翻转 `claimSwitch` 使 `applyClaim` 复活"这条路径不成立，别再试。

## 七、影响边界

仅泄露：内部错误码语义、路由存在性、微服务归属。
**无**任何业务数据、**无**写入、**无**配置变更（`claimSwitch` 复读仍为 2）。定 low。

## 八、失败时的常见原因

1. **打错域名**：用主站前端域名打 `/hall/api/*` → SPA 404/310B 假阴性；必须用 api_domain。
2. **token 头填了随机假值** → 网关 410099「设备已被登出」，且无 `x-env-*` 头；
   零凭据场景要**整字段删除**。
3. **k1 派生错** → 解密乱码；必须 `md5(token + md5(token).hexdigest())[2:18]`。
4. **ZeroPadding vs PKCS7** 只试一种 → 172B 密文解不开；两种都试并校验明文以 `{` 开头。
5. **把 404/172B 当明文** → 这是加密空壳，需要解密才看得出是 `{time,version}`。
6. 把 89B 明文响应当作"服务端不加密"的异常 —— 89B 档（方法错位）确实可能是明文，属正常现象。

## 九、证伪条件

1. 对已知挂载 action 用错 method 不再返回 `200 + code:119990000`，而回落 `404/172B`
   → 三档 oracle 的归因失效。
2. `404/172B` 解密后不再是 `{time, version}` 空壳 → 档位标定失效。
3. 某条写语义候选在正确 method 下返回非 `404/172B`（如字段级 required / 410xx）
   → "该 prefix 无写 action"被推翻。

## 十、与既有条目的关系

- kb#776：同前缀三条**读** action 的配置泄露（getSiteGuaranteeRule 等）与 404 档换新说明。
- kb#772：`getPayFieldOss` 四域字段契约。
- kb#723：agent/promote 的 GET-POST 方法错位假阴性（同族、不同前缀）。
- **本条**：把三档 oracle 抽成可复用判据，并给出 12+3 发写面阴性收口。