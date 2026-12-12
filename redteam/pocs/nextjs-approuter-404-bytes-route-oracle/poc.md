# Next.js App Router：用 404 整页字节数做路由存在性判据（每组自定义 404 边界的体积是线性可预测的）

## 原理
Next.js App Router 的 not-found 页在给定构建下是固定的模板串，请求路径会被原样嵌入 HTML（含 RSC flight 数据里的路径段），因此同一路由组下的 404 响应体长度对路径呈严格线性：

    bytes_404 = BASE + len(path) + K * segments

其中 BASE、K 由构建决定（含 chunk hash、build id 长度等）。

## 实测标定法（2 发即可）
对同组两个已知不存在的不同长度路径各发 1 发，记 Content-Length / size_download，解出 BASE 与 K：

    26685 + len(path) + 4 * segments   ← ai-airdrop.com /admin 组，2026-11-12 构建（实测 26709 / 26715，零偏差）

判据：
- 404 且长度**精确等于**公式 → 路由不存在（真 not-found，不是 WAF 伪造：状态码是 404 而非 200）
- 404 但长度偏离 → 该组存在同路径的自定义 not-found 或中间件介入，需要另立基线
- 200/307/其他 → 路由存在

## 致命坑：换构建就漂移
同站点不同部署的 404 体积会变（chunk hash / build id 长度变化）。同一站点的三个样本：11-12 构建走 26685+len+4*seg，11-11 旧构建同路径响应恒定小 105B（/api/admin/auth 26607 vs 应 26714；/api/admin/orders 26609 vs 应 26714）。**跨天复用常量会把真 404 误判为「偏离」。每次部署后必须重取 2 个已知 404 路径重标定。**

## 用法要点
- 与 307（真正受保护路由）/ 401（真 API 鉴权）/ 200（真页面）三态组合使用，比纯状态码判据更能区分「Next 全局 404」与「自定义 not-found」。
- 前缀不同的路由组（/admin vs /api）可能各有自己的 not-found，BASE 不同，要分组标定。
- 只读 GET、串行 ≥2s 即可，不触发任何业务逻辑。

## 复用记录
ai-airdrop.com：/admin 组 27 个认证辅助子页（forgot/reset/setup/2fa/mfa/invite/register/activate/password-reset 等）全部按公式精确命中 404，据此判定「无可零鉴权自助重置/绑定 2FA 流」，省掉对每个页面的人工读体比对。