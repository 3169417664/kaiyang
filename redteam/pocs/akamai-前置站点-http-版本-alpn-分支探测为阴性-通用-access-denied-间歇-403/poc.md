结论（阴性）：HTTP/1.1、HTTP/2、HTTP/3(QUIC/UDP443) 对该目标不构成边缘绕过分支——同 UA 同路径三协议返回逐字节一致（状态码/长度/body sha256/x-cache-key），Pragma: akamai-x-get-extracted-values 在 h3 下同样兑现（同 65–75 条 x-akamai-session-info、同 AKA_PM_PROPERTY_NAME/VERSION/FWD_URL）；边缘 403 规则在三种协议下同样生效且响应同长同 cache-key，h3 的 Access Denied 页与 h1 仅 Reference 行不同。

必须排除的两个假象：
1) Akamai 通用 Access Denied 403 会在高请求量下按客户端速率/惩罚盒随机出现：同一 URL 间隔 ~1s 在 403↔200 翻转，同一时刻三协议结果相同；UA（浏览器 UA vs curl UA）与路径都不能稳定预测；响应头恒定含 ASE_PBOX_ACTION=deny / ASE_PB_DURATION=10 / ASE_PB_COND_124530（200 与 403 都有，是策略配置不是状态）。判据：若某 403 与 HTTP 版本、路径、UA 都不相关且会自行恢复，就是速率/惩罚盒而非规则分支；须冷却 ≥100s 后复测取基线。
2) nginx 404 页长度差异可能只是 UA 造成的 msie_padding（Chrome UA 触发 7 条 padding 注释 555B；非 Chrome UA 153B），不是 HTTP 版本差异。

复测要点：curl --noproxy '*' --http1.1/--http2；h3 用 aioquic（curl 7.81 无 --http3）；固定单一非 Chrome UA 做基线；每路径每协议 ≥2 轮；比对 body sha256 + x-cache-key + AKADBG session-info，而不要用 403/200 作为判据。