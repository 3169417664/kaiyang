# 管理后台 SPA 零凭据整包可达 → 管理 API 拓扑与真金动作入参泄露

## 0. 结论

公开 API 主机上部署着**内部管理控制台**（HTML 里带 `noindex,nofollow`，说明运营方本意是隐藏而非公开），
零凭据即可整包下载。其未混淆的内联 JS 完整暴露管理接口清单、双认证头契约，以及四类**真金动作**的入参结构。
未认证访问 `vault/*` 一律 401（无业务数据），因此本条定性为**管理面拓扑泄露**，不是非授权数据读取。

## 1. 前置条件

- 无需任何账号、Cookie、Token、Referer。
- 目标 443/tcp 公网可达（Caddy 直出）。
- `curl -sk --noproxy '*'` 直连；串行 ≥1s；只发只读 GET 与空 JSON。

## 2. 复现步骤

### 2.1 阴性对照（必做，否则 200 没有意义）

```bash
curl -sS --noproxy '*' -D - "https://<HOST>/v1/internal"
# 期望：HTTP/1.1 404, Content-Length: 70
# {"error":{"code":"not_found","message":"That address was not found."}}
```

若一个必然不存在的路径也返回 200 + 同一个 SPA 壳 ⇒ 该主机是**通配兜底**，后续 200 不能证明路由存在。

### 2.2 主判据：零凭据整包可读

```bash
curl -sS --noproxy '*' -o admin_v1.html \
  -w 'code=%{http_code} len=%{size_download} ct=%{content_type}\n' \
  -A 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36' \
  "https://<HOST>/v1/admin"
# → code=200 len=47957 ct=text/html; charset=utf-8
```

响应体特征（缺一不可）：

- `<title>Kpali admin</title>`（标题名随产品变）
- `<meta name="robots" content="noindex,nofollow">`
- `passphrase` / `code`（6 位，placeholder `000000`）/ `vcode` 输入框 —— 口令门 + 短码门两段式登录

### 2.3 阳性对照（可选，确认该主机业务面正常）

```bash
curl -sS --noproxy '*' "https://<HOST>/v1/otp/catalogue"     # → 200 / 84003B / application/json
```

### 2.4 零发包提取接口清单

页面**没有外部 `<script src>`**，全部逻辑在单块内联 JS（本例 31203 字符）。落盘后离线提取：

```bash
grep -oE "['\"]/v1/admin/[A-Za-z0-9_/{}\$.-]*" admin_v1.html | sort -u
grep -oE "x-admin-[a-z-]+" admin_v1.html | sort -u
```

提取到的认证头契约（前端 fetch 封装）：

```js
fetch('/v1/admin' + path, {
  headers: {
    'Content-Type': 'application/json',
    'x-admin-session': session,   // 第一段：口令换来的会话
    'x-admin-vault'  : vault      // 第二段：金库门
  }
})
```

共 20 条 `/v1/admin/*` 路由。本例**实测确认**的 6 条：

| 路径 | 语义 |
|---|---|
| `POST /v1/admin/session` | 口令/短码换会话（错误码 `refused`） |
| `POST\|GET /v1/admin/vault/state` | 金库状态 |
| `/v1/admin/vault/key` | **写运行密钥** |
| `/v1/admin/vault/promo/fund` | **注资促销额度** |
| `/v1/admin/vault/sell/{id}/settle` | **卖卡结算裁决** |
| `/v1/admin/vault/holds/release` | **释放资金冻结** |

（其余路径以现场 bundle 提取为准，不要凭记忆补全。）

### 2.5 守卫形态（空 JSON，5 发以内）

```bash
curl -sS --noproxy '*' -X POST -H 'Content-Type: application/json' -d '{}' "https://<HOST>/v1/admin/session"
# → 401 / 77B {"error":{"code":"refused","message":"That code is not valid. Start again."}}

curl -sS --noproxy '*' -X POST -H 'Content-Type: application/json' -d '{}' "https://<HOST>/v1/admin/vault/state"
# → 401 / 55B {"error":{"code":"refused","message":"Sign in again."}}
#   GET 同路径同样 401/55B → GET/POST 同守卫，门在 handler 之前
```

## 3. 判据分级

| 观察 | 定性 |
|---|---|
| 只有 SPA 壳 + 内联 JS 可见，`vault/*` 全 401 | 管理面拓扑泄露（info-leak，medium）：拿到完整 API 说明书与真金动作入参，可直接用于定向口令/会话攻击 |
| `vault/*` 无凭据返回业务数据 | 升级为**非授权管理面**（critical），按数据面定性 |
| JS 里 grep 出 `sk_live` / `AIza` / 32–64 位 hex / JWT | 升级为**凭据泄露**，另立条目 |

## 4. 常见失败原因

| 现象 | 原因 / 处理 |
|---|---|
| `/v1/admin` 404，但 `/admin` 200 | 前缀不同，去前端 bundle 的 base 常量反推，别用字典猜 |
| 200 但长度与随机路径完全一致 | SPA 兜底页，非真实路由；用 §2.1 的阴性对照排除 |
| 200 但 body 是空壳 / `<!doctype html>` 一行 | 静态资源被剥离，改抓 `assets/*.js` chunk 逐个 grep |
| 内联 JS 被混淆 | 找 `.map` / 逐个 chunk grep `x-admin-`、`/v1/admin/` 字符串常量 |
| 请求 401 且无说明 | 该实例给整个 `/v1/admin` 加了来源限制（IP 白名单/VPN），降级为"需内网" |

## 5. 影响与下一步

- 拿到的是**管理后台的完整说明书**：两个认证头名、口令门与金库门的交互方式、四类真金动作的精确入参字段。
  这省去了对 `/v1/admin/start` 口令门做定向验证时的全部猜测成本（可直接按字段构造请求、按错误码区分阶段）。
- 本条**未**注册、未下单、未写任何数据，也未尝试口令。
- 下一步（另立条目再落库）：对 `/v1/admin/session` 做小规模口令/短码验证（严格限次），或从 bundle 里找前端常量泄漏的默认值。

## 6. 检索词

admin SPA、管理后台暴露、前端 bundle、内联 JS、接口清单、info-expose、noindex、x-admin-session、
x-admin-vault、vault、金库、拓扑泄露、零凭据、Caddy