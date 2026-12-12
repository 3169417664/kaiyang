# photo.hazewang.cn 后台懒加载 chunk 泄露 OpenAPI 凭据签发面

## 0. 与邻近条目的关系

- kb#27645 记录的是 `admin.hazewang.cn` 主 bundle 的通用管理面（卡台余额/发卡/CDK/代理下单/手工加款）。
- 本条是**另一台主机** `photo.hazewang.cn` 的**独立懒加载 chunk**，暴露的是 `/api/admin/openapi/*` 这一套凭据签发/余额调整接口，主 bundle 内 `grep admin/openapi` 为 0 —— 属于不同部署、不同功能面，不重复。

## 1. 前置

- 零账号 / 零 Cookie / 零 Token；目标公网可达。
- `curl -k --noproxy '*'` 直连；带桌面 UA（本例 Chrome/131）+ 同源 `Origin` / `Referer`。
- 只读 GET；不要调用签发/余额类写接口。

## 2. 命中 chunk

```bash
H=https://photo.hazewang.cn
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
curl -sk --noproxy '*' -A "$UA" \
  -H "Origin: $H" -H "Referer: $H/admin/" \
  -D hdr.txt -o OpenApiPage.js \
  "$H/admin/assets/OpenApiPage-DuPh55r6.js" \
  -w '%{http_code} %{size_download}\n'
```

命中：`200` + `text/javascript` + **134,972B**。文件名哈希随构建轮换，必须以当次 `/admin/` 的 asset manifest / import 映射现取，不要抄死 `DuPh55r6`。

```bash
# 负控 1：主 bundle 内不应出现该前缀
grep -c 'admin/openapi' main.js           # 期望 0
# 负控 2：随机 chunk 名应 404
curl -sk --noproxy '*' -o /dev/null -w '%{http_code}\n' "$H/admin/assets/OpenApiPage-zzzzzzzz.js"
```

`grep 0` 是本条的关键：只抓主包会漏掉整个面，必须从 `n.u=` / `import(` 映射枚举懒加载 chunk。

## 3. 提取路由与契约

```bash
grep -oE '"/api/admin/openapi/[A-Za-z0-9_./{}$:-]*"' OpenApiPage.js | sort -u | tee routes.txt
wc -l routes.txt      # 本例 35
```

本例覆盖的敏感面（按语义归类）：

| 方法/路径 | 作用 | 关键回显 |
|---|---|---|
| POST `/api/admin/openapi/keys` | 签发 API key | 一次性回显 `hz_api_` 前缀明文 key |
| POST `/api/admin/openapi/integrations` | 创建合作方 | 签发 `hz_partner_` 前缀 key |
| POST `/api/admin/openapi/integrations/{id}/rotate` | 轮换合作方 key | 新 key 一次性回显 |
| POST `/api/admin/openapi/integrations/{id}/claim-code` | 生成钱包领取码 | 领取码明文 |
| POST `/api/admin/openapi/recharges` | 手工充值 | 余额变更 |
| POST `/api/admin/openapi/adjustments` | 余额调整 | 余额变更 |
| DELETE `/api/admin/openapi/keys/{id}` | 删除 key | — |

同时可从 chunk 里还原每个请求体的字段名与必填关系（对象字面量 + 表单校验规则），足以在拿到会话后直接构造调用。

## 4. 唯一的 liveness 判据（只读）

```bash
curl -sk --noproxy '*' -A "$UA" -H "Origin: $H" -H "Referer: $H/admin/" \
  -w '\n[%{http_code} %{size_download}B]\n' \
  "$H/api/admin/openapi/overview"
# 期望：401 / 25B / {"message":"请先登录"}（或同义中文提示）
```

判据：401 + 明确的登录提示 ⇒ 该前缀是真实后端路由（存在且受鉴权），不是前端假路径。其余 34 条**未验证**，报告中不得写成“可未授权调用”。

## 5. 常见失败原因

| 现象 | 原因 / 处置 |
|---|---|
| 主包 grep 0 就收工 | 该面只在懒加载 chunk；先枚举 chunk 清单 |
| chunk 404 | 哈希已轮换；从当次 `/admin/` 入口重新取文件名 |
| 返回 HTML 兜底 | 路径不对（可能是 `assets/` 之外的前缀）；用入口 HTML 里的真实 src |
| 走代理后 JS 被截断 | 响应被改写/000；`--noproxy '*'` 重放 |
| 把 401 当“不可利用” | 401 只证明存在；是否可越权需另证，但蓝图本身已是信息泄露 |
| 直接调 POST 签发接口 | 写面，禁止；本条只做只读探测 |

## 6. 边界

- 已证：chunk 匿名可读、35 条路由与请求体契约完整、`overview` 为真实后端（401）。
- 未证：其余 34 条的可达性/鉴权强度；未签发任何 key、未生成领取码、未改余额。
- 定级 medium：泄露的是凭据签发与资金调整的精确打击面；若后续证明可未授权调用，应升级并单独入库。