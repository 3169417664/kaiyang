能力边界（money.com qa/staging/prod 实测，约 129 只读 GET）：
- 通道：qa.money.com / staging.money.com / prod money.com，均需 --noproxy '*' --resolve <host>:443:13.33.67.115 直连 CloudFront；走记录代理时文章页/栏目页会被 CF 挑战拦成 403 "Just a moment..." 5.7KB（首页豁免）。
- 三档页面基线：qa 首页 301952B(homepage_v2)/文章 191262B(article)/栏目 200359B(category-page)；staging 294248/189444/196584；prod 294093/189170。
- 变体：query template|layout|view|partial|component|theme|tpl|mub|__mub|type|contentType|x-content-type|x-element-template|x-element-view|skin|amp（值 1/home/index/mobile/amp/raw/article/category-page/../../../etc/passwd）；header X-Element-Template/X-Template/X-View/X-Element-Content-Type；cookie template/layout/view。
- 结果：全部 200，size 与基线完全一致，归一化（tw-[fm]-<uuid> / CSP nonce）后 sha256 与基线逐字节相同 ⇒ 参数对渲染零影响。
- SSTI 判据：{{7123*3}}（URL 编码，唯一乘积 21369）投在全部参数与 header 上，响应既无 21369 也无原样串 ⇒ 值未进入模板执行上下文，也无反射。
- 差分方法学：直接 cmp 会看到 ~112B 差异（28 段），全部是每请求随机 SVG filter/mask id tw-f-/tw-m-<uuid36>；必须用同 URL 重取两次做对照，再归一化 UUID+nonce 后比 sha，否则会把随机噪声误判为"参数分叉"。
结论：该面封口，别再在 Element 预览/生产实例上重复投模板选择参数；要打模板面应回到路径级管理 API（/admin//editor//templates//fragments/）或 WP 侧写面。