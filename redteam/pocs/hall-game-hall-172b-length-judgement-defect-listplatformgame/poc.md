# 「172B = 未挂载」判据是错的：同长度三态并存，补 1~2 个必填参数即跃迁 code:1

## 一句话

同族博彩站群 `/hall/api` 的 chipher 响应里，**172B 只是"明文 ≤128B 经 ZeroPadding 后 base64 成 24×16 字节"的必然长度**，与"是否挂载"毫无关系。同一 action 在三种完全不同的语义下都是 172B：① `missing request parameter`（code:119990019）、② `code:1 success`（空集）、③ 网关未注册空壳 `{version,time}`。历史按体长判"未挂载"的结论出现约 14% 系统性误判。`listPlatformGameV2` 与 `listSubGameSummary` 就是被误判的两叶：补上真实必填参数后直接返回万级业务数据。

## 前置条件

- 零账号（部分叶无 token 亦可）；如需会话：token + uid，`k2 = md5(token+uid)[:16]`。
- python3 + pycryptodome；`curl -sk --noproxy '*' --http2` 直连（该族对平台代理常 TLS 握手失败 = 最常见假阴性）。
- 只打**同后端 `/hall/api` 网关**（判据：响应带 `x-env-backcenter-biz-game-manager` 等头）；打主站前端域只会回 SPA 404。
- 解密：AES-128-CBC / IV=`5421698523412578` / ZeroPadding，密文为裸 base64（先试 PKCS7 unpad，失败再 `rstrip(b"\x00")`，两种都试并校验明文以 `{` 开头）。

## 复现步骤

### 0) 先取真实参数值（不要猜）

```bash
API=https://<api_domain>; SC=<siteCode>; MAIN=<主站域>
curl -sk --noproxy '*' --http2 -D h0 -o cate.body \
  -H "siteCode: $SC" -H "domain: $MAIN" -H 'platformType: 5' \
  -H 'language: en' -H 'currency: PKR' -H 'x-version: 7.6.53' -H 'x-data-mode: plain' \
  "$API/hall/api/game/hall/listPlatformCateLoadV2"
# 解密后 data[] 给 p0=分类id、p1=分类名、l[].t9=platformId、t10=平台名
# 例：Slot=3、JILI=315、PG=200
```

### 1) 判据缺陷单变量对照（同 action / 同头族 / 同 172B）

```bash
# A) 无参 → 200 / 172B，解密 {"msg":"missing request parameter","data":null,"code":119990019,"version":"v2.12.0"}
curl -sk --noproxy '*' --http2 -o A.body \
  -H "siteCode: $SC" -H "domain: $MAIN" -H 'platformType: 5' -H 'language: en' \
  -H 'currency: PKR' -H 'x-version: 7.6.53' -H 'x-data-mode: plain' \
  "$API/hall/api/game/hall/listPlatformGameV2"

# B) 补两个必填 → 仍 200 / 172B，解密 {"code":1,"msg":"success","data":[],"version":"v2.12.0"}
curl -sk --noproxy '*' --http2 -o B.body \
  -H "siteCode: $SC" -H "domain: $MAIN" -H 'platformType: 5' -H 'language: en' \
  -H 'currency: PKR' -H 'x-version: 7.6.53' -H 'x-data-mode: plain' \
  "$API/hall/api/game/hall/listPlatformGameV2?categoryId=1&platformId=1"

# C) 同前缀随机 action → 200 / 172B，解密仅 {"time":...,"version":"v2.12.0"}（GW_MISS）
curl -sk --noproxy '*' --http2 -o C.body ... "$API/hall/api/game/hall/qaRnd<random>"
```

**三态同长 172B**：这就是判据缺陷的决定性证据——单看 `size_download=172` 无法区分成功/缺参/未注册，必须解密看 `code`。

### 2) 补真实列值 → 跃迁到真实业务体

```bash
# 双必填，缺一不跃迁（实测单给 categoryId 或单给 platformId 都回 119990019）
curl -sk --noproxy '*' --http2 -D h1 -o game.body \
  -H "siteCode: $SC" -H "domain: $MAIN" -H 'platformType: 5' -H 'language: en' \
  -H 'currency: PKR' -H 'x-version: 7.6.53' -H 'x-data-mode: plain' \
  "$API/hall/api/game/hall/listPlatformGameV2?categoryId=3&platformId=315"
# 命中：200 / 38232B → 解密 {"code":1,"msg":"success","data":[{"g0":3150051,"g1":"Money Coming","g9":3,"g10":315,...}, ...]} 共 1166 条
# 响应头由 2 枚 x-env 增为 4 枚：biz-game-manager + biz-ops + biz-upms + gateway-external
```

```bash
# 第二叶（明文响应，不走密文）：单必填 categoryId
curl -sk --noproxy '*' --http2 "$API/hall/api/game/hall/listSubGameSummary?categoryId=3" \
  -H "siteCode: $SC" -H "domain: $MAIN" -H 'platformType: 5' -H 'language: en' \
  -H 'currency: PKR' -H 'x-version: 7.6.53' -H 'x-data-mode: plain'
# 命中：200 / 31087B 明文 {"code":1,"msg":"success","data":[{"t4":3,"g":[...]}]}
# 无参时仅 102B code:119990019（历史上被当"未挂载"）
```

### 3) 参数名正确性对照

```bash
curl -sk --noproxy '*' --http2 ".../listPlatformGameV2?categoryId=999&platformId=315" ...
# 200 / 74B {"code":1,"msg":"success","data":[]} ⇒ 参数名对、值越界只回空集
```

## 判据

**已挂载**：解密/解析后 `code:1`（无论 data 是否空集）。
**缺必填**：`code:119990019` + `msg:"missing request parameter"`。
**未注册**：仅 `{"time":...,"version":"v2.12.0"}`（无 code/msg）。
**绝不能**用 HTTP 状态码或 `content-length` 作判据。

## 影响边界

泄露物为**游戏目录**：gameId、游戏名、platformId、分类码、平台代码（JILI/PG/PP/JDB/MW/HB/FC/BBIN…）以及 categoryId↔platformId↔平台代码全映射（15 分类 / 106 平台位）。**无**余额、订单、用户数据、商户号、密钥。同类叶 `listTryGameV2` 无 token 即回 200/267948B，故 game/hall 目录面本身接近公开数据 ⇒ 定 low，不夸大。本轮未产出任何资金/订单语义写叶或余额变化；game/hall 命名空间 14 个前端已引用 action 全为 `list*/live*/get*` 只读叶。

## 失败时的常见原因

1. **只给一个参数**：本叶双必填（categoryId + platformId），缺一恒 119990019。
2. **参数值瞎填**：`platformId` 必须取自 `listPlatformCateLoadV2` 的 `t9`，且要匹配该分类 `t4`；同名多 ID（JDB=310/332、MG=313/1040）不能按名称唯一化。
3. **按 172B 判死**（本条要纠正的核心错误）：必须解密后看 `code`。
4. **打了主站前端域**：SPA 404 假阴性。
5. **走代理**：TLS 握手失败或密文被改写。
6. **token 头填随机假值**：可能落 410099 门；零凭据场景应整字段删除。
7. **解密乱码**：k1/k2 用错（无 token 用 `md5(staticToken+md5(staticToken))[2:18]`，带会话用 `md5(token+uid)[:16]`）；填充按 PKCS7 与 ZeroPadding 两种都试。

## 与既有条目的关系（重要）

- kb#790 记录 "404/172B = 未注册" 的三档 oracle —— **本条修正该判据**：172B 同样可能是 `code:1 success` 或 `missing parameter`；`404` 与 `172B` 都不能单独作判据，必须解密看 `code` 字段。同批复核 218 个历史 172B body：纯空信封 187、code:1 20、119990019 10、119990000 10、119990008 1 ⇒ 至少 31 个"172B"实为已挂载，系统性误判率约 14%。
- kb#27602 覆盖 `listPlatformCateLoadV2`（参数真值表来源）；本条覆盖 `listPlatformGameV2` 与 `listSubGameSummary` 两叶及判据纠正。