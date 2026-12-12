# 结论
CDN/对象存储桶的对象名"随机 UUID/时间戳"不具备访问控制语义。只要能证明 URL 被站点自身页面（og:image、封面图、sitemap、结构化数据）公开，就等于"公开数据"。

# 判据（阳性）
- 无 Cookie/无 Authorization/跨站 Referer/爬虫 UA/多个边缘 IP 全部返回同一 `content-length` + 同一 etag/sha256 → 该对象是"公共读"，不是"命中了某个会话"。
- 该对象 URL 出现在站点 HTML 的 `og:image` / `twitter:image` / JSON-LD `image` / 列表页 `coverImage` / `sitemap.xml` / robots `Allow` → 证明可被爬虫与任意访客取得，"不可枚举"论点失效。
- 主站自带图片优化/代理端点（如 Next.js `/_next/image?url=`）零鉴权回源同一对象 → 第二暴露面；即使下架子域对象，主域 URL 仍可取。
- `cf-cache-status: HIT` + `max-age` → 事后仅删源文件无法即时止损，必须 purge。

# 判据（阴性 / 上界）
- `PUT /<new-object>` 返回 401（Cloudflare/R2 拒写）→ 不能覆盖投毒、不能写马。
- `?list-type=2` / `?prefix=` / `?delimiter=/` 返回 404（R2 Public access 模板）→ 对象名不可枚举，读取面仅限已知 URL。
- 因此该类漏洞的可利用上界为"数据读取"（PII/支付卡/凭据），不能直接换服务器或数据库权限；如无其它写入面，不要试图落地 webshell。

# 敏感内容取证要点
- OCR 三重复核：整图 → 关键带 6x 裁切 → autocontrast+2x 整图；三处一致才落结论。
- 卡号真伪：Luhn PASS + BIN 落段 + 卡号区 Laplacian variance > 100（排除打码/模糊）；同时用同批教程图的 `1234 5678 9012 3456`（Luhn FAIL）做对照，证明判别有效。
- 不臆造字段：无标签的数字只按"位置 + 未标名预填值"记录，不写成第二张卡 CVC。

# 修复
后台目录（`/admin-uploads/**`）整体私有化，改预签名 URL 或鉴权代理；前台封面/og:image 与后台目录物理隔离；上传侧做敏感信息（卡号/证件）检测；代理端点对远程 URL 做来源白名单；purge 边缘缓存并视泄露物轮换。