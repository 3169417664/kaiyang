# 前端公开 bundle 硬编码 Pinata pinning 凭据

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
即：凭据并非"遗留注释"，而是被生产代码实际引用的写凭据。

## 前置条件
- 目标是 SPA / Next.js / Vite 站点，静态资源无需认证即可访问。
- 站点把 IPFS 上传做在前端（常见于 DAO 头像、提案元数据、NFT metadata），而不是走自有后端代签。

## 复现步骤
1. 取首页 HTML，列出所有 `/assets/*.js`（主 bundle）。
2. 从主 bundle 里正则提取懒加载 chunk 文件名（`<name>-<8位hash>.js`），**全部下载**——凭据常在被懒加载的业务模块里，不在主 bundle。
3. 对全部 chunk 做两条 grep：
   - 服务调用点：`api.pinata.cloud`、`pinning/pinFileToIPFS`、`pinning/pinJSONToIPFS`
   - 凭据变量：`pinata_api_key`、`pinata_secret_api_key`
4. 对命中的 chunk 单发 curl 存证：`curl -sS -k -D- 'https://<host>/assets/<chunk>.js'`。

## 判据
- HTTP 200 且 `content-type: application/javascript`，匿名可取 → 是生产公开资源。
- 同一文件中「凭据常量定义」与「headers:{...} 使用点」同时存在 → 泄露成立，不是死代码。
- 仅凭据常量而无使用点 = 可能是历史残留，降级为低危线索；仅使用点无常量（从后端/环境注入）= 不成立。
- 混淆后变量被拆散（`'a'+'b'`、字符串数组表）时需要回溯到 headers 使用处再还原。

## 失败常见原因
- 只扫主 bundle，没下懒加载 chunk → 直接漏。
- 文件名写死：hash 随发布变化，每次重新从 index.html / 主 bundle 提取。
- 本地有 HTTP 代理时拿到代理页或被 TLS 重置 → 加 `--noproxy '*'` 或核对 `content-type`。
- CDN 缓存旧版本 → 换节点/加随机 query 对比体积与 hash。

## 影响与边界
- 该凭据是 **IPFS pinning 写权限**：可向目标账户 pin 任意文件/JSON（消耗配额、污染 pin 列表、影响网关可用性）。
- 若同一 key 在 Pinata 后台还带 unpin / 管理权限，可能删除或影响既有治理元数据（头像、提案文件）。
- api.pinata.cloud 属第三方服务，**未经授权不得实测滥用**；本条只确证"凭据暴露 + 生产代码引用"这一事实。

## 修复建议
- 前端不要持有 pinning 密钥；改为后端代理上传并做大小/类型/身份校验。
- 已泄露的 key/secret 立即在 Pinata 后台轮换，并核查 pin 列表与配额异常。
