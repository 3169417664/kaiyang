## 指纹（站点层）
- 站点文案："因支付通道风控，本站仅支持 USDT 支付"、"虚拟币双向匿名"；客服只走 Telegram。
- 常见同机文件（/www/wwwroot/site/ fish、fish_browse、options(payment_address/permission_address/private_key/contract_method/authorized_amount)。

## 拿到 RCE/DB 后必读（数据面）
1) `.env`：OWNER_PRIVATE_KEY / RECEIVE_ADDRESS / USDT_CONTRACT(=TXxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx 为主网) / CONTRACT_METHOD(=controlAndTransferToken) / TRANSFER_API(http://127.0.0.1:3001/api/transferFrom)。
2) `wallets.json`：OWNER/RECEIVE/PERMISSION_1..N 明文 address+privateKey。
3) `options` 表：payment_address（收款/归集地址）、permission_address、private_key、authorized_amount（approve 授权额度）。
4) `fish` 表：鱼苗地址 fish_address / permissions_fishaddress / usdt_balance；`bot.js:processTRCTransfer` = 监控→以权限私钥调 transferFrom→把 victim USDT 划到 payment_address 并按 share_profits 给代理分成。
5) PHP 沙箱里 PDO 常被 disable_functions 隐藏，但 `require 'vendor/autoload.php'` 后可 class_exists('PDO')=Y，可直连 MySQL 全量读。

## 3001 本地签名服务
- POST /api/transferFrom {fromAddress,toAddress,amountUint256,privateKey,contractAddress,methodId,tokenAddress}；GET /health 探活。仅绑 127.0.0.1（一般），需先有目标机 shell 或 SSRF 才能调用。
- 目标机通常可出网（https 可达 api.target139.example.com），由服务端 tronweb 广播真实主网交易——只要有余额的私钥+已授权 victim，即可真实划钱。

## 资金真伪判据（必做，防误报）
- `curl https://api.target139.example.com/v1/accounts/<addr>`：`data:[]` = 主网无账户（空私钥/未部署）；有 data 则看 `balance`(sun/1e6=TRX) 与 `trc20[{USDT: value}]`(value/1e6=USDT)。
- `/v1/accounts/<addr>/transactions?limit=5` 看是否有链上活动。
- 内部 DB 的 wallet_users.balance / fish.usdt_balance 是记账值，≠链上资产；常出现"数千万内部余额 + 链上 0.01 USDT"的仿制/演练件。
- 收款地址只持垃圾代币（symbol 888.888888 等 6 位精度）而 USDT 仅 0.01 → 典型 testnet/仿制。

## 合规红线
只做只读记录（读配置、链上查询），**不得调用 transferFrom 发起任何转账**；该系统的受害者资金不可动。
