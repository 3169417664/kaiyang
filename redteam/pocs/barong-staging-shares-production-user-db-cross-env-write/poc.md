# Barong staging 与生产共用用户数据库（跨环境写传播）

## 结论

- staging 子域 **不是** 独立沙箱：与生产是同一 Barong 2.7.0（git_sha 3d7fe81）、同一 Cloudflare zone 的镜像部署。
- **session 存储独立**：stage 的 `_barong_session` 投到生产 → `401 {"errors":["authz.invalid_session"]}`。
- **用户表共用**：同一账号在 stage 登录得到的 `uid` / `created_at` 与生产完全同一行；在 stage 写 `data` 字段，生产同接口立刻返回该标记与同一 `updated_at`。
- 结论：staging 侧（通常防护更弱、允许自助注册/测试数据）取得的认证或写能力，等于直接读写生产真实用户数据。

## 前置条件

1. 一个在共享库中真实存在且已验证的 Barong 账号（**不要**用未验证账号，未验证账号可能不落 `users` 主表）。
2. 该账号能登录 staging 并拿到 `csrf_token` + `_barong_session`。
3. 能直连两站点（有 Cloudflare 时用 `curl --noproxy '*'`，避免本机代理污染结论）。

## 复现步骤

### 1) 生产基线

```bash
curl -sS --noproxy '*' -i \
  -H 'Cookie: _barong_session=<PROD_SESSION>' \
  https://<PROD_HOST>/api/v2/barong/resource/users/me
```

记录 `uid`、`created_at`、`data`、`updated_at`。示例（实测）：

```
HTTP/2 200  433B
data={"language":"en"}  updated_at=2026-11-03T19:56:10Z
```

### 2) staging 登录，取共享库身份

```bash
curl -sS --noproxy '*' -i \
  -H 'Content-Type: application/json' \
  -d '{"email":"<EMAIL>","password":"<REDACTED>"}' \
  https://<STAGE_HOST>/api/v2/barong/identity/sessions
```

示例回显（实测）：

```
HTTP/2 200
{"email":"<EMAIL>","uid":"ID778D4F3A86",...,"csrf_token":"261e72b216e5de9573b7","created_at":"2026-11-03T19:56:10Z"}
Set-Cookie: _barong_session=5efe6ec4...
```

**判据 A**：这里的 `uid` 与 `created_at` 与步骤 1 逐字相同 → 两个环境指向 `/resource/users/me` 的同一行。

### 3) 反证：会话不共用

把步骤 2 的 `_barong_session` 拿去打生产：

```bash
curl -sS --noproxy '*' -i \
  -H 'Cookie: _barong_session=<STAGE_SESSION>' \
  https://<PROD_HOST>/api/v2/barong/resource/users/me
```

期望（实测）：

```
HTTP/2 401
{"errors":["authz.invalid_session"]}
```

说明：**只是 session 独立，用户数据仍共用**。这一步能排除"session 也共享"的另一种（更严重的）成因。

### 4) 在 staging 写入探针字段

```bash
curl -sS --noproxy '*' -i -X PUT \
  -H 'Cookie: _barong_session=<STAGE_SESSION>' \
  -H 'X-CSRF-Token: <STAGE_CSRF_TOKEN>' \
  -H 'Content-Type: application/json' \
  -d '{"data":"{\"language\":\"en\",\"i6761probe\":\"a7f3\"}"}' \
  https://<STAGE_HOST>/api/v2/barong/resource/users/me
```

期望（实测）：

```
HTTP/2 200  457B
data 含 "i6761probe":"a7f3"，updated_at=2026-11-04T14:20:24Z
```

注意 `data` 是**字符串化的 JSON**，内层引号要转义；`X-CSRF-Token` 必须用 staging 登录返回的那个。

### 5) 生产立刻回读（关键判据）

```bash
curl -sS --noproxy '*' -i \
  -H 'Cookie: _barong_session=<PROD_SESSION>' \
  https://<PROD_HOST>/api/v2/barong/resource/users/me
```

期望（实测）：

```
HTTP/2 200  457B
data 含 "i6761probe":"a7f3"，updated_at=2026-11-04T14:20:24Z
```

**判据 B**：生产返回的 `data` 与 `updated_at` 与步骤 4 **逐字一致**（不只是字段在，`updated_at` 必须同为 stage 写入的那个时间）。至此共用用户库成立。

### 6) 还原（必做）

把 `data` 写回基线值，两站各回读确认：

```bash
curl -sS --noproxy '*' -i -X PUT \
  -H 'Cookie: _barong_session=<STAGE_SESSION>' \
  -H 'X-CSRF-Token: <STAGE_CSRF_TOKEN>' \
  -H 'Content-Type: application/json' \
  -d '{"data":"{\"language\":\"en\"}"}' \
  https://<STAGE_HOST>/api/v2/barong/resource/users/me
```

实测：还原后两站均返回 `433B, data={"language":"en"}, updated_at=2026-11-03T19:56:10Z`，与步骤 1 基线一致。

## 失败/误判排查

| 现象 | 原因 |
|---|---|
| staging 登录 200 但 `uid` 与生产不同 | 两库其实独立；或用了未验证/测试专用账号（未落同一 `users` 表） |
| 生产回读 401 `authz.invalid_session` | 用的是 stage session（正常，说明 session 独立）；必须换生产自己的 session 读 |
| PUT 返回 403 / "CSRF token invalid" | `X-CSRF-Token` 取自另一站或已过期；用当前登录响应的那个 |
| PUT 200 但生产的 `updated_at` 没变 | 只比了 `data`、没比 `updated_at`；也确认生产回读的是同一 `uid` |
| 生产回读拿到 433B 旧值 | 缓存（Cloudflare）→ 加时间戳 query 或稍等再读一次复核 |
| `data` 写入后前端行为异常 | `data` 是应用配置（含 language 等），还原前别放非 JSON 或破坏性键 |

## 影响面

- 在 staging 侧取得的任一认证态/写权限 = 生产用户数据的读写权（本类接口 `resource/users/me` 直接落 `users.data`）。
- staging 通常允许自助注册、关闭验证码、暴露测试入口 → 获取认证的成本远低于生产。
- 严重度按 medium 记：直接敏感数据读面有限（`users/me` 仅本人行），但它是把 staging 弱点升级为生产影响的放大通道；如果 staging 侧存在 IDOR/批量写接口，等同生产越权。
