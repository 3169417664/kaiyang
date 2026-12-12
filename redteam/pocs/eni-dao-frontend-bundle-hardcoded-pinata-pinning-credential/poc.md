# 前端公开 bundle 硬编码 Pinata 账号级凭据

## 结论形态
生产静态 JS 中同时出现：
```
const gateway = "https://<project>.mypinata.cloud/ipfs/",
      key  = "<PINATA_API_KEY>",      // 真值入库时脱敏为 <REDACTED>
      sec  = "<PINATA_SECRET_API_KEY>";
...
fetch("https://api.pinata.cloud/pinning/pinFileToIPFS", {headers:{pinata_api_key:key, pinata_secret_api_key:sec, ...}})
fetch("https://api.pinata.cloud/pinning/pinJSONToIPFS", {headers:{pinata_api_key:key, pinata_secret_api_key:sec, ...}})
```
即：凭据并非"遗留注释"，而是被生产代码实际引用的**账号级**写凭据（legacy key，非 scoped JWT）。

## 前置条件
- 目标是 SPA / Next.js / Vite 站点，静态资源无需认证即可访问。
- 站点把 IPFS 上传做在前端（常见于 DAO 头像、提案元数据、NFT metadata），而不是走自有后端代签。
- 能直连 api.pinata.cloud 与项目专属网关 `<project>.mypinata.cloud`。

## 复现步骤（静态确证）
1. 取首页 HTML，列出所有 `/assets/*.js`（主 bundle）。
2. 从主 bundle 里正则提取懒加载 chunk 文件名（`<name>-<8位hash>.js`），**全部下载**——凭据常在被懒加载的业务模块里，不在主 bundle。
3. 对全部 chunk 做两条 grep：
   - 服务调用点：`api.pinata.cloud`、`pinning/pinFileToIPFS`、`pinning/pinJSONToIPFS`
   - 凭据变量：`pinata_api_key`、`pinata_secret_api_key`
4. 对命中的 chunk 单发 curl 存证：`curl -sS -k -D- 'https://<host>/assets/<chunk>.js'`。

## 判据（静态）
- HTTP 200 且 `content-type: application/javascript`，匿名可取 → 是生产公开资源。
- 同一文件中「凭据常量定义」与「headers:{...} 使用点」同时存在 → 泄露成立，不是死代码。
- 仅凭据常量而无使用点 = 可能是历史残留，降级为低危线索；仅使用点无常量（从后端/环境注入）= 不成立。
- 混淆后变量被拆散（`'a'+'b'`、字符串数组表）时需要回溯到 headers 使用处再还原。

## 凭据权限范围验证（实测判据）
拿到 key/secret 后按下面顺序打，全部只读优先：

| # | 请求 | 判据 |
|---|---|---|
| 1 | `GET https://api.pinata.cloud/data/testAuthentication`（带 `pinata_api_key` / `pinata_secret_api_key` 头） | 200 `{"message":"Congratulations! You are communicating with the Pinata API!"}` = 凭据有效且为账号级 |
| 2 | `GET /data/userPinnedDataTotal` | 200 返回 `pin_count` / `pin_size_total`，可量化影响面 |
| 3 | `GET /data/pinList?status=pinned&pageLimit=100&pageOffset=0`（翻页） | 200 且 rows 含 `ipfs_pin_hash` / `metadata.name` / 时间；条数覆盖 pin_count = 全量资产可枚举 |
| 4 | 查看返回里是否有 `date_unpinned` 非空的历史记录 | 有 = 连已下架历史也可读，暴露用户行为 |
| 5 | `POST /pinning/pinJSONToIPFS`（唯一 marker 测试对象） | 200 返回 `IpfsHash` = 有写权限；再经 `<project>.mypinata.cloud/ipfs/<hash>` 取回 = 品牌网关可承载任意内容 |
| 6 | `DELETE /pinning/unpin/<自建测试hash>` | 200 `OK`，复核 `date_unpinned` 写入 = 有删除能力（只删自建对象） |
| 7 | `GET /users/apiKeys` | 403 `NO_SCOPES_FOUND` = 权限边界，不能自建新 key |

## 影响
1. **数据暴露**：全量 pin 的 CID、文件名、大小、时间可被非预期枚举，含平台自有资产（静态图、配置文本）、各 DAO 的用户元数据（名称/头像/about/website）与治理提案正文；多数 CID 未被公开页面索引。
2. **品牌域名内容投放**：可 pin 任意内容并经平台专属网关对外提供，用于钓鱼/违规内容并归因平台。
3. **可用性破坏**：unpin 能力可批量下架既有 pin，使前端图片、元数据、提案链接集体失效。
4. **配额/成本占用**：匿名可写满存储配额，导致正常业务上传失败。
5. **完整性**：IPFS 内容寻址使既有 CID 内容不可篡改，但删除（unpin）与新增可做。

## 失败常见原因
- 只扫主 bundle，没下懒加载 chunk → 直接漏。
- 文件名写死：hash 随发布变化，每次重新从 index.html / 主 bundle 提取。
- 本地有 HTTP 代理时拿到代理页或被 TLS 重置 → 加 `--noproxy '*'` 或核对 `content-type`。
- CDN 缓存旧版本 → 换节点/加随机 query 对比体积与 hash。
- 拿到的可能是 scoped JWT（前缀非 legacy key）→ pinList/unpin 可能 403，此时按 scope 判定影响面，不要断言全量。
- testAuthentication 200 但 pinList 403 → key 有效但 scope 受限，影响面降级。

## 处置与纪律
- 唯一允许的写操作是写入一条带唯一 marker 的无害测试 JSON，并在同一轮 `unpin` 清理；严禁触碰业务 pin。
- 凭据真值脱敏为 `<REDACTED>`，只留受控台账。
- 修复：立即吊销并轮换该 key/secret；pinning 移到服务端代传；改用限定 scope + 过期 + 用量上限的 scoped JWT；必须前端上传时用短时效预签名 URL；对专属网关启用 allowlist/访问控制；审计 pinList 与异常用量。

## 实测记录（脱敏）
- 入口：`https://<host>/assets/useEnvFactoryAddress-<hash>.js`（998 字节，匿名可取），内嵌 `pinata_api_key=<REDACTED>` / `pinata_secret_api_key=<REDACTED>`，并真实调用 `pinning/pinFileToIPFS`、`pinning/pinJSONToIPFS`。
- testAuthentication → 200；userPinnedDataTotal → `pin_count=260`、`pin_size_total=21827064`；pinList 三页共 260 条（另含已 unpin 历史共 274 条）。
- 抽检 230 条小体积 pin：DAO 名称/头像/about/website、治理提案文本、用户上传图片；未发现私钥/助记词/RPC 密钥（未穷尽大体积与更早历史）。
- 写测试：pinJSONToIPFS 写入 87 字节 JSON → 200 `IpfsHash`，经专属网关取回一致；随后 unpin → 200 `OK`，pinned 计数 260→261→260，账号状态还原。
- 边界：`GET /users/apiKeys` → 403 `NO_SCOPES_FOUND`。