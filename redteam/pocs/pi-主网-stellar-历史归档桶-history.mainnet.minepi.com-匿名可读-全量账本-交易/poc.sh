# Pi 主网历史归档桶速查

- 主机：history.mainnet.minepi.com（CNAME mainnet-history2.sfo2.cdn.digitaloceanspaces.com；Cloudflare 104.18.42.227 / 172.64.145.29）
- 桶根 GET / → 403 AccessDenied（mainnet-history2，无 ListBucket），对象路径全部匿名可读
- 清单：/.well-known/stellar-history.json → {version:2, server:"stellar-core 28.0.1", currentLedger, networkPassphrase:"Pi Network", currentBuckets[11], hotArchiveBuckets}
- 检查点 = ledger % 64 == 63；文件名用该 ledger 的 8 位 hex；目录 = hex 前 6 位按 2 切
- 可读对象：history-<cp>.json / ledger-<cp>.xdr.gz（64 个 LedgerHeaderHistoryEntry）/ transactions-<cp>.xdr.gz（每 ledger 一条 TransactionHistoryEntry）/ results-<cp>.xdr.gz / scp-<cp>.xdr.gz / bucket-<hash>.xdr.gz
- 记录框架：[uint32 BE (0x80000000|len)][len 字节 XDR]（gzip 解压后）
- 用途：全量账户余额（bucket LIVEENTRY→data.account.balance int64 stroops，last_modified_ledger_seq）+ 全量交易，离线对账；Horizon 仅作交叉校验
- 示例：cp=29677759(0x01c4d8bf) → /ledger/01/c4/d8/ledger-01c4d8bf.xdr.gz（200, 14514B），其 29677759 entry hash 与 Horizon 一致
- 注意：这是 Stellar 网络设计上的公开归档，不按漏洞上报；价值是绕过 Horizon 101 req/s 速率限制做批量导出