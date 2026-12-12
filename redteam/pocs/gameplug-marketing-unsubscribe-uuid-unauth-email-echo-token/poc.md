# 邮件退订 capability URL：零鉴权 GET 即执行退订 + 明文回显绑定邮箱 + token 永不失效

## 指纹

- 路由形如 `GET /api/marketing/unsubscribe/<UUIDv4>/`，**必须带尾斜杠**，UUID **大小写敏感**。
- 响应是完整 HTML 页面（不是 JSON），文案固定，可直接当内容 oracle 用。
- `OPTIONS` 回 `405` + `allow: GET, POST, HEAD`，说明是普通 Django 视图，
  没有 DRF 的自描述/内容协商（带 `Accept: application/json` 也仍回 HTML）。

## 前置条件

- **一枚来自目标站真实营销邮件的 unsubscribe UUID**。来源：自有收件域收到的邮件
  （例如弃单提醒 / 订阅确认），邮件正文 `Unsubscribe: https://<host>/api/marketing/unsubscribe/<uuid>/`，
  header 里通常还带 `List-Unsubscribe` / `List-Unsubscribe-Post: List-Unsubscribe=One-Click`。
- **不需要任何账号、Cookie、Authorization**。
- 出网可达目标；本任务中需 `curl --noproxy '*'` 直连（平台代理会造成假阴性）。
- 请求间隔 ≥4.5s，避免触发站点/边缘限速。

## 复现步骤

### 0) 连通性阳性对照（先做，排除边缘层挡死）

```bash
curl -sk --noproxy '*' -A "$UA" -w '\n%{http_code} %{size_download}\n' \
  "https://<host>/api/health/"
# → 200 / 63B  {"status":"healthy"}
```

### 1) 方法面自描述

```bash
curl -sk --noproxy '*' -X OPTIONS -D - -o /dev/null \
  "https://<host>/api/marketing/unsubscribe/<uuid>/"
# → HTTP/2 405，size 0，allow: GET, POST, HEAD
```

### 2) 主判据：匿名 GET 即执行退订并回显绑定邮箱

```bash
curl -sk --noproxy '*' -A "$UA" \
  "https://<host>/api/marketing/unsubscribe/<uuid>/"
# → 200 / ~9.5KB HTML
#   可见文本：
#     You've been unsubscribed.
#     <owner@example.com> has been removed from <Site> marketing emails.
```

判据：HTTP 200 **且** 页面里的邮箱与承载该 token 的邮件 `To:` 头**逐字一致**。
> 同一 token 重复投递返回 `You're already unsubscribed. / <同一邮箱> won't receive marketing emails`
> —— 复用态仍回显邮箱，说明 token 用后不失效。

### 3) 阴性对照：随机同形 UUID

```bash
curl -sk --noproxy '*' -A "$UA" \
  "https://<host>/api/marketing/unsubscribe/$(python3 -c 'import uuid;print(uuid.uuid4())')/"
# → 200（状态码同为 200）/ ~9.4KB HTML
#   可见文本：Link not recognised. / This unsubscribe link is invalid or has expired.
```

**状态码不区分三态，只能靠内容区分** —— 这是本类条目最容易误判的点。

## 四态内容 oracle

| 态 | 内容 | 含义 |
|---|---|---|
| A | `You've been unsubscribed. / <email> has been removed ...` | token 有效且首次使用 |
| B | `You're already unsubscribed. / <email> won't receive ...` | token 有效但已用过（**不失效**） |
| C | `Link not recognised. / invalid or has expired` | UUID 不存在 |
| D | `404 / 179B Django Not Found` | 路由不匹配（缺尾斜杠、大小写不符、路径被改） |

→ 可用 A/C 二分判定任意 UUID 是否为真实联系人 token（存在性 oracle）。
→ UUIDv4 为 128bit，**不可枚举**，所以这个 oracle 的实战价值仅限于「已知/泄露的 token 批量判定」。

## 路由严格性（顺手排掉额外可达面）

```bash
curl -sk --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' \
  "https://<host>/api/marketing/unsubscribe/<uuid>"        # 无尾斜杠 → 404 | 179B
curl -sk --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' \
  "https://<host>/api/marketing/unsubscribe/$(echo <UUID> | tr 'a-f' 'A-F')/"   # 大写 → 404 | 179B
```

## 影响定界（如实，不要外推）

**成立：**

- 零凭据可执行退订动作（GET 即落库、无二次确认页）。
  实际含义：任何会预取链接的邮件安全网关（Safe Links 类）都会把收件人静默退订。
- 零凭据可读该 token 绑定邮箱。
- token 永不失效 → 一次泄露 = 永久 PII 回显 + 可反复触发退订。

**未成立（本意图的核心假设被证否）：**

- 响应体除页脚 support 邮箱外，**唯一 PII 就是绑定邮箱**；
  即使 token 取自「弃单提醒」邮件，也**不回吐** `order_id` / `order_number` / `code` / `serial` / `redeem_url`。
- 因此它**不构成**订单详情（(uuid+order_number) 双键那类）的绕过读面，
  也拿不到任何礼品卡/兑换凭证上下文。

## 假阴性排查

1. **缺尾斜杠 / 大小写不符** → 恒 404 Django Not Found，容易误判「端点下线」。
2. **只看状态码** → 三态全是 200，必须比对正文文案与字节数。
3. **走了代理** → 返回代理页或 000；改 `--noproxy '*'`。
4. **用了猜测的 UUID** → 永远是 C 态；必须用真实邮件里的 token 才能验证 A/B 态。
5. **请求过密** → 限速后可能回 429/挑战页，与「token 无效」很像；间隔 ≥4.5s。
6. **拿 JSON Accept 头去测** → 仍回 HTML（不是缺陷，是本视图没有内容协商），别据此判断端点不同。

## 可复用判据清单

1. `OPTIONS` → 405 + `allow: GET, POST, HEAD` = 普通 Django 视图，无 DRF 描述面。
2. 真实 token 回显邮箱 == 邮件 `To:` 头 → token→email 映射真实（不是静态文案）。
3. 随机 UUID 不回显邮箱 → 阴性分支，排除「模板里硬编码了一个邮箱」。
4. 同 token 二次投递仍回显邮箱 → 证明 token 无失效机制。
5. 响应字段面只有 email → 结论封在 info leak，不要升级成订单/凭证读取。