# 8741 低熵种子派生面 — 离线全阴（intent 43573）

## 目标地址集（8）
adminWallet 0x5a00f9fd6dc9c468444dfc38fb9e02396cc394e0
backendSigner 0xe678d7d20ecad32cf81a1f2d7cac512dddea96c6
withdrawFeeRecipient 0x7537616a9c4ea2499bc68f95a5da3cefdceb8356
treasury 0xcce2702f9c5f359e1c0b1068a6ece1df67fb1e66
userB 0x2679c01ecffdadc9e9561d70a909e633af752621
MEAA_A 0xfec9278f4a8c737fe0f53157c84bbbfc2599b671
MEAA_B 0xd617d946fd92fc9b4742cf9f339dfe8c5c07f528
USDT_BSC 0x55d398326f99059ff775485246999027b3197955

## 语料（10,280 条）
平台标识优先（domain/vhost/8 地址/2 个 Nodereal key/4 个真实 txHash + 变体）、项目词表 52×27 后缀、
角色词 18、project×role×6 分隔符双向、三串、稠密网格、标识串×role、拼音 30 词、弱私钥模式 1,437。

## 派生
直接私钥 7 类哈希；BIP32 keccak/sha256 种子 × m/44'/60'/0'/0/{0..9}；m/49'、m/84'；
BIP39-PBKDF2(salt=mnemonic) × {0..4}。共 298,542 个唯一私钥，10,280 语料 100% 覆盖，hits=0。

## 对照
hardhat 私钥 → 0xf39F…2266 OK；助记词派生与 eth_account 一致；50 随机键交叉 0 不一致；阳性对照可命中 → PASS。

## 结论
admin 身份密钥只能来自高熵生成 + 真实泄露（社工/浏览器 profile/供应链/历史备份），不在当前产物与低熵语料半径内。
与 fact#10459（产物密钥盘点）、fact#39050（公开框架默认助记词）、#14572/#38772（签名 k 复用阴性）互为正交。