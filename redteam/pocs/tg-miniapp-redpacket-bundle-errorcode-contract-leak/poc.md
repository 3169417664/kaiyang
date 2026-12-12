# Telegram Mini App 生产 bundle 未混淆 → 红包接口服务端判定语义全泄露

## 一、适用场景

目标为 Telegram Mini App（TMA）形态的红包/礼品卡平台，前端为 Vite 构建的多 chunk SPA。生产环境**未做混淆、未剥离错误码映射**，静态资源公开可下载，导致：
- 红包领取接口全部服务端错误码明文可见；
- 详情接口的完整响应字段结构与前端分流顺序可离线还原；
- 其中 `bcg_rp_own` 直接证明服务端存在「不能领自己的红包」归属校验分支，`bcg_rp_device` 证明存在设备维度防刷。

这不是「可直接获卡」的漏洞，而是**审计面/测试设计面**的泄露：无需凭据即可离线拿到服务端判定维度，从而把盲猜变成字段级 oracle。

## 二、前置

- 零凭据，静态资源公开。
- 优先离线分析已落盘的历史 bundle；需复核线上版本时 `curl -sS --noproxy '*'` 直取（注意 CF WAF 可能拦业务接口，但静态资源通常可达）。
- 只读，不实际领取、不消耗真实红包。

## 三、复现步骤

```bash
T=https://tg.<root>
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# 1) 定位 chunk：首页 / 主包 grep 出 RedPacketClaim 的 hash
curl -sS --noproxy '*' -A "$UA" "$T/" -o index.html
grep -oE '/assets/[^"]*RedPacketClaim[^"]*\.js' index.html
grep -oE '/assets/[^"]*tg_[^"]*\.js' index.html | sort -u

# 2) 下载并直接看错误码表（生产未混淆）
curl -sS --noproxy '*' -A "$UA" "$T/assets/tg_chunk_RedPacketClaim-<hash>.js" -o rp.js
head -c 2000 rp.js

# 3) 还原分流顺序与字段
grep -oE 'bcg_rp_[a-z_]+:"[^"]+"' rp.js
grep -oE '\{[^{}]*success[^{}]*data[^{}]*\}' rp.js | head

# 4) 同家族 Wallet/coins 模块继续提取金币抵扣、礼包开启契约
grep -oE '/assets/[^"]*Wallet[^"]*\.js' index.html
```

## 四、从 bundle 可直接得到的判据

错误码表（逐字形态）：

```
bcg_rp_not_found  → v3p_rp_err_not_found
bcg_rp_expired    → v3p_rp_err_expired
bcg_rp_exhausted  → v3p_rp_err_exhausted
bcg_rp_own        → v3p_rp_err_own
bcg_rp_daily_limit→ v3p_rp_err_limit
bcg_rp_device     → v3p_rp_err_device
bcg_rp_unavailable→ v3p_rp_err_unavailable
```

详情接口契约（`detail(code)`）：

```
{ success: boolean, unavailable?: boolean, code?: string,
  data: { claimed?: any, mine?: boolean,
          status: 'active'|'exhausted'|'expired',
          enabled?: boolean, ... } }
```

前端分流顺序：`claimed` → 已领；`mine` → `bcg_rp_own`（不能领自己的）；`status !== 'active'` → exhausted/expired；`enabled` 为假 → unavailable。

领取接口（`claim(code)`）：`{ success: boolean, ... }`。

## 五、把泄露变成 oracle（后续测试判据）

- 匿名 / 跨用户请求详情：返回 `success=false` 且 `code=bcg_rp_not_found` ⇒ 读取受控（不会区分存在性）。
- 返回 `success=true` 且 `data.mine=true` 或 `data.claimed` 有值 ⇒ 跨用户可读，归属校验缺失。
- claim 侧已确认存在 `own`（归属）与 `device`（设备风控）两条分支 ⇒ 测试重点放在「换账号领他人码」「同设备多账号」「同账号多设备」，不必盲猜参数名。
- 响应结构与前端契约一致时，可直接用 `code` 字段做分流；不一致说明前后端脱节，oracle 失效。

## 六、失败原因与边界

- 线上 chunk 返回 404 或内容与落盘文件不符 ⇒ 是历史版本，当前已剥离/换 hash，本条对当前版本不成立。
- 实际 `redpackets/{code}` 响应结构与上述 `{success, unavailable, code, data}` 不符 ⇒ 前端契约与后端脱节。
- 影响边界（如实）：仅前端源码/接口契约泄露，不含密钥、token、用户数据；不能直接获卡。定 low。