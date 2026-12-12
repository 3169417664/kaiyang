# 公开代码托管泄露：Prisma 迁移文件里的商户 HMAC 密钥 + 签名算法

> 归类：info-leak（供应链 / 代码托管泄露）
> 已验证部分：**泄露本身**（公开仓库匿名可读、内容为真实 secret_key 与签名 webhook、端点可解析）
> 未验证部分：**对该 secret 在生产租户上的复用**（凭据标注为 dev/central，未向其发送任何请求）

## 0. 前置条件
- 能访问公网 `raw.githubusercontent.com` / `api.github.com`，无需任何账号或 token。
- 已知目标品牌名、上游聚合商名，或从目标站点/前端 bundle/报错页/CHANGELOG 里拿到的上游 monorepo 名。

## 1. 定位泄露点（三条入口，按命中率排序）

1) **GitHub 代码搜索**（最有效）
```
https://github.com/search?q=%22secret_key%22+%22merchants%22+%22webhook_url%22+extension%3Asql&type=code
# 或 REST（需 token）：GET /search/code?q="<品牌>"+merchants+extension:sql
```
把 `<品牌>` 换成聚合商/白标/供应商名，也可直接搜 webhook 主机片段（如 `integrations.<brand>`）。

2) **从目标侧反查上游仓**
   - 前端 bundle / sourcemap 里出现的内部包名、org 名；
   - 站点 CHANGELOG.md 里的 commit 链接（常指向私有仓，但它会暴露**仓名与提交注释**，可作为下一步的搜索词）；
   - 目标报错页里泄露的模块路径。

3) **Prisma 项目的惯例路径**（直接猜）
```
libs/prisma/**/migrations/<timestamp>_*/migration.sql
prisma/migrations/<timestamp>_*/migration.sql
```
这类"种子/测试数据"迁移经常把生产/联调凭据以 `INSERT INTO merchants (...)` 形式写死。

## 2. 只读取证（零凭据）

```bash
# ① 拉迁移文件
curl -sS --noproxy '*' -o mig.sql -w '%{http_code} %{size_download}\n' \
  https://raw.githubusercontent.com/<owner>/<repo>/<branch>/libs/prisma/client-aggregator/migrations/<timestamp>_add_<merchant>_merhant/migration.sql

# ② 判据：200 且正文含 INSERT INTO merchants 与 secret_key / webhook_url 的实际值
grep -nE "INSERT INTO merchants|secret_key|webhook_url" mig.sql
```

本靶实测正文形态（值已脱敏）：
```sql
INSERT INTO merchants (id, name, currencies, secret_key, webhook_url, created_at, updated_at)
VALUES ('<MERCHANT_ID>','<MERCHANT_NAME>','{USD}','<REDACTED>',
        'https://integrations.<env>.<vendor-domain>/<product>/v1/<REDACTED>',NOW(),NOW());
```
- `secret_key`：32 位小写 hex（即 16 字节随机串，直接作 HMAC key 用）。
- `webhook_url`：路径里自带一段 uuid，本身也是不可枚举的调用凭据。

## 3. 签名算法还原（同仓库几乎一定一起泄露）

服务端校验实现（guard）读取四个头：
```
x-merchant-id   x-timestamp   x-nonce   x-sign
```

e2e / 测试 helper 里的签名生成（原文语义）：
```js
const signature = crypto.createHmac('sha1', merchant.secret_key)
                        .update(queryString)
                        .digest('hex');
return { ...headers, 'x-sign': signature };
```
- 算法：**HMAC-SHA1**，输出小写 hex。
- `queryString`：**参与签名的全部 header 按键名排序**后拼成的 `URLSearchParams` 串（不是 JSON body，也不是原始 query）。
- 于是「secret_key + 排序规则」= 可为任意参数离线生成合法签名，无需接触服务端。

离线复现骨架：
```python
import hmac, hashlib, time, uuid
def sign(secret, merchant_id, extra_headers=None):
    h = {"x-merchant-id": merchant_id,
         "x-timestamp": str(int(time.time()*1000)),
         "x-nonce": uuid.uuid4().hex}
    h.update(extra_headers or {})
    qs = "&".join(f"{k}={h[k]}" for k in sorted(h))   # URLSearchParams 语义，注意 URL 编码
    h["x-sign"] = hmac.new(secret.encode(), qs.encode(), hashlib.sha1).hexdigest()
    return h
```

## 4. 环境归属判定（关键，别把 dev 当生产）

```bash
# webhook 主机存在性与归属
curl -s "https://dns.google/resolve?name=integrations.<env>.<vendor-domain>&type=A"
# 本例 → 104.18.41.15 / 172.64.146.241（Cloudflare 前置，说明是真实对外集成端点）
```
- 主机名里的 `dev` / `central` / `staging` / `test` 是强信号：泄露的是**联调环境租户**。
- 端点真实存在 ≠ 生产共用同一密钥。生产是否复用需在授权范围内用伪造签名打生产接口验证（看返回是「签名错误/401」还是业务响应）。
- 供应链价值：顺该仓库可以追溯 K8s Secret 的注入来源、租户配置表与其它环境的同名迁移文件。

## 5. 失败时的常见原因（排查顺序）

| 现象 | 原因 |
|---|---|
| 200 但正文是 `404: Not Found` | raw 路径的 owner/repo/branch 变了；用 `api.github.com/repos/<o>/<r>/git/trees/<branch>?recursive=1` 列出全树再定位 |
| 文件在但值是 `xxxx` / `***` / `<REDACTED>` / 从 env 读取 | 只有结构泄露，无凭据；继续找种子数据、e2e fixture、docker-compose、`.env.example` |
| `git clone` 提示需要认证 | 仓库私有；此时 CHANGELOG 的 commit 链接只提供仓名，需转向 fork / 第三方镜像 / 公开 PR / 包管理器产物 |
| 有 secret 但伪造签名始终 401/403 | ① timestamp 超出容忍窗口（常见 ±5min，用服务端时间为准）；② nonce 一次性/已缓存；③ queryString 拼接细节不一致（排序大小写、URL encoding、是否含空值头）；④ 签名 key 不是这条 secret（生产另一套） |
| 签名过了但业务拒绝 | 商户状态/币种/限额/白名单限制，与签名无关 |

## 6. 处置建议
- 立即吊销/轮换该 `secret_key`，并把迁移文件里的真实凭据改为占位符（迁移应按 env 注入，不应含数据）。
- 检查同一仓库其它 `migration.sql`、`.env*`、`docker-compose.yml`、e2e fixture 是否含生产凭据。
- 对 webhook 端点加 IP 白名单或双向 TLS，避免单靠共享密钥。
