# pgw 收银台面在 88TVB 主站不存在的判定

## 结论
kb#508 不适用于 https://www.88tvb.win —— 该站用 SPA history fallback 把任意未匹配路径都回成 200 首页 HTML，
会让「路径存在性」判定系统性假阳性。本站收银台/存款面的真实形态是 `/wps/relay/MCSFE_*`、`/wps/relay/MCS2_*`
方法族 + `x-mid` ModuleId 头（DPSTBAS3 / DPSTUN3 / DPSTUNQR3 / DPSTWC3 / DPSTWRS3 / DPSTPG3 / DPSTQQ3 / DPSTQPQR3 / DPSTEPAY3），
不是 `/api/vN/cashier*`。

## 复现（匿名只读 GET）
```bash
req() { curl -4 -sk --noproxy '*' --max-time 25 -A "$UA" "$@"; }
# 候选挂载点（无头 / 带头）
req -H "Pgw-Authorization: $(printf '1:2:3'|base64)" https://www.88tvb.win/api/v1/cashier/configurations
req -H "Pgw-Authorization: $(printf '1:2:3'|base64)" https://www.88tvb.win/api/v2/cashier-config
# 决定性对照 1：随机不存在路径（SPA 基线）
req https://www.88tvb.win/zzz-not-exist-$RANDOM/x
# 决定性对照 2：真实 API 前缀（JSON 基线）
req https://www.88tvb.win/wps/member/info
```
实测：
- 候选两路径 → 200 / 2158B / text/html / md5=626458c9db23ff413770b26f2482cc2f，带不带 Pgw-Authorization 都一样
- 随机不存在路径 → 200 / 2158B / **同一 md5** ⇒ 候选路径只是 SPA 兜底
- /wps/member/info → 400 / 128B / application/json / #543-nv680 ⇒ 真实 handler 会回 JSON

## 可复用判据（写进后续所有路径存在性判定）
1. **先建 SPA 基线**：请求一个随机超长不存在路径，记下 status/size/md5。
2. 候选路径若与该基线**逐字节同构**，判定为「handler 不存在」，无论状态码是不是 200。
3. 再取一个**已知真实 API 前缀**作阳性对照，确认该站在未匹配时确实返回 JSON 而非 HTML。
4. 缺 1+3 任一步，「200 说明接口存在」这个推论都不成立。

## 本站转向建议
通道面地图不看 pgw，看 `/wps/relay/MCS2_tpsDeposit*` 与 `MCSFE_depositByLaunchUrl/QRImageUrl/VipGeneral/VirtualWallet`
——每个渠道一个独立 handler + 独立 ModuleId，goal（充值回调伪造上分）的枚举面即「逐 DPST* ModuleId 找 enabled=1 且验签最弱者」。

## 静态侧佐证
- 286MB 已落盘 bundle 中 `Pgw-Authorization` / `pgwApiUrl` / `pgw_merchant_id` / `cashier` 全 0 命中
- `pgw` 的 8 处命中经上下文核对全是 base64 密文块与 webpack 模块 ID（`n("PGW+")`、`tPgW:`）
- btoa 仅 `btoa(t)` 与两段 `btoa(h+":"+_)`，不存在弹药依赖的三段 `btoa(merchant:account:session)`
- 线上首页 brand=30059_2026-09-16 10:22:16 与逆向 bundle 版本一致，静态结论对当前线上版本有效