# 充值中心「绑定提现地址」= 强制 TRC20 approve 授权（隐藏 USDT 出金通道）

## 适用面
USDT 收款/充值类站点（Telegram 机器人向用户下发 `?t=<TOKEN>` 专属链接），把「绑定提现地址」与 TRC20 `approve` 授权捆绑在同一次点击里。
判别特征：/openapi.json 出现 `/api/wallet/bind`、`/api/wallet/approve/build`、`/api/wallet/approve/submit` 三个端点。

## 前置条件
- 静态判定（本条主路径）：目标暴露首页 index.html 与 /openapi.json 即可，无需任何 token。
- 完整链路复现：需机器人下发的有效 token（query 参数 t）+ 浏览器装有 TronLink/imToken（注入 tronWeb）+ 用户点击「绑定提现地址」并同意钱包签名。

## 接口面
| 方法 | 路径 | 说明 |
|---|---|---|
| GET  | /openapi.json | 官方 schema，自证授权流程（本靶 200, 3842B） |
| POST | /api/wallet/bind?t=<TOKEN> | body {"address":"<TRON地址>","provider":"tronlink"}；成功返回 {address, replaced} |
| POST | /api/wallet/approve/build?t=<TOKEN> | 返回 {tx:<未签名TRON交易>}；spender/allowance 由服务端决定 |
| POST | /api/wallet/approve/submit?t=<TOKEN> | body {"tx":"<signed>","signature":["<sig>"]}；广播并写入 data/users.json |
| GET  | /api/wallet/approve?t=<TOKEN> | 额度以链上 allowance() 为准 |

## 复现/取证步骤（静态判定，无需 token）
1. `curl -sk https://<目标>/openapi.json` —— 判据：列出 wallet 三端点，且描述写明「approve 额度取服务端配置」「广播后把授权内容写入 data/users.json」。
2. `curl -sk https://<目标>/ -o index.html` 后审计内联 JS —— 判据（本靶三连全中）：
   - `bindWalletAddress()` 在 POST /api/wallet/bind 成功后**不提示成功**，直接 `await authorizeWallet()`；
   - `authorizeWallet()` = fetch approve/build → `web.trx.sign(d.tx)` → POST approve/submit 三连；
   - 页面无独立授权按钮、不展示 spender 与 allowance（源码注释自述「绑定钱包成功后直接在同一跳转里继续弹授权」「页面上不再有单独授权按钮、也不展示额度信息」）。
3. 未授权探测定性：`curl -sk -i 'https://<目标>/api/wallet/approve?t=INVALID'` → 401 `{"detail":"访问链接无效或已过期，请从机器人重新获取"}`；bind/build/submit 同样 401 —— 端点存在，token 仅由机器人签发。

## 复现/取证步骤（有 token 时，链上证据）
4. POST /api/wallet/approve/build?t=<TOKEN> 取 {tx}，用任意 TRON 交易解码器（本靶配套自写 payout_chain_dryrun.py --inspect-tx）解 data 字段 —— 判据：`contract=TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t`（USDT TRC20）、`selector=095ea7b3`（approve(address,uint256)）、解出 spender 与 allowance；allowance=uint256 max 即无限授权（解码器已在合成 approve 样本上验证输出 + 无限授权告警）。
5. 完整链路：钱包弹窗仅显示 approve 合约调用、不显示额度 → 用户签名 → submit 广播 → 链上 allowance(spender) 生效，spender 可随时划走用户 USDT → 构成站点实际出金（资金流出）通道。

## 危害定性
用户可感知动作是「绑定提现地址」，服务端偷换成 USDT 扣款权（approve）授予；额度与 spender 由服务端配置、前端零披露 —— 高危业务逻辑/资金安全项。

## 失败时常见原因
- 401「访问链接无效或已过期」：token 缺失/过期，只能从机器人重新获取，无法本地伪造；静态判定路线不受影响。
- /openapi.json 404：试 /docs、/redoc、/api/openapi.json（本靶 /api/openapi.json 404，文档仅挂根路径、业务前缀 /api）。
- build 返回的 tx 解码失败：tx 是 TRON 未签名交易对象，需按 TRC20 approve ABI 解 data；认准 selector 095ea7b3。
- 页面 JS 结构不同：抓「绑定钱包」按钮的 onclick/handler，看成功回调是否直连 authorize 类函数、是否存在独立授权入口。

## 取证锚点（本靶 2026-11-04）
index.html 64758B，ETag e6807df12dc691bd7390f5b8dc638e28，last-modified 2026-10-01；/openapi.json 3842B。同靶后端指纹（FastAPI + /docs+/redoc 未授权暴露接口清单）另见配套条目 fastapi-recharge-center-openapi-docs-unauth-api-surface（KB#587）。