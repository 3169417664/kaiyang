# 方法：用"同 uid 改默认地址"做签名覆盖字段差分（无需第三方验签）

前提：任意钱包登录账号（见 qzino 钱包免验证建号条目）JWT。
1. emit deposit.getSwappedConnectUrl {} 取 iframeSrc，记录 signature 与 walletAddress；
2. 若该账号还有非默认充值地址：profile.getAddress {chain:"erc20"} 拿 addressId；
3. emit profile.changeDefaultAddress {chain:"erc20", address:"<新地址>", addressId:"<_id>"}（缺 addressId 报 13025 Data format error）；
4. 再取 getSwappedConnectUrl：walletAddress 变化则 signature 必变（证明签名覆盖该字段）；改回原地址 signature 精确复原（证明确定性、无 nonce）。
5. 离线重算：base64 输出 32 字节 → 先试 HMAC-SHA256/SHA-256 对 raw query(去 signature)、k=v 子集、纯 walletAddress、JSON 等模板，key 试 apiKey/md5(apiKey)/bytes.fromhex(apiKey)/产品名；全灭则密钥为私有、不可从客户端伪造。

本例结果：qzino↔Swapped 签名覆盖 walletAddress、无过期、密钥私有；未向 connect.swapped.com 发请求（第三方不在当时授权范围）。