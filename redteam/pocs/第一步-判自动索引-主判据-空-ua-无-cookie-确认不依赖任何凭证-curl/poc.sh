# PHP 上传目录匿名自动索引导致持卡人 PII 公网可读

## 前置条件
- 目标为 PHP/共享主机站点（LiteSpeed/Apache 默认 mod_autoindex），业务目录下存在用户上传文件。
- 无需任何账号、Cookie、User-Agent。
- 本机代理/fake-ip 环境下必须 `--noproxy '*'`，必要时 `--resolve <域名>:443:<源站IP>` 直连。

## 复现步骤与判据（已实测）
1. `GET /php/` → 200 autoindex，列出 `uploads/ db.php scripts.php error_log`。说明整个 script 根目录都可列。
2. `GET /php/uploads/cards/` → 200 / 38208B，列出约 110 个文件：
 - `front_*.jpg`（最大 4.9MB）、`back_*.jpg` —— 用户上传的礼品卡正反面照
 - `receipt_*.png` —— 付款回执
 - `attachments.tsv`(74845B)、`q_validator.tsv`(31965B)、`q_giftcards.tsv`(34380B)、
 `decoded.txt`(2.2MB)、`pack_mail.tgz`(70MB)、`scan.sh`(1808B)、`parser.log`
3. `GET /php/uploads/cards/q_validator.tsv`（`Range: 0-299`）→ 206，首行形如
 `1 GIFT-7C1CB697 <mail> NULL Apple Gift Card purchase ... 425.00 USD ... usdt`
 → 证明这是真实在营收卡验证业务库，而非静态模板。

## 危害（含交叉面）
- 除受害者卡照/回执外，还含"前序验证者"留存的持卡人 PAN/CVV 邮件包聚合产物
 （`pack_mail.tgz`/`decoded.txt`/`q_*.tsv`/`scan.sh`），即一份可直接用的持卡人支付卡数据集。
- 共享主机形态（`/root/`）：同主机其他站点也可能在 `/root/` 或同域其他路径交叉暴露，
 建议顺带 `GET /` 下探 host 是否共享、以及 `/php/error_log` 等 companion 文件。

## 失败常见原因
- 403：开了 `Options -Indexes`；改试精确文件名或换子目录。
- 404 但文件在：子目录名猜错（cards/photos/receipts/uploaded 都试）。
- 回落 SPA/统一错误页：反代/CDN 接管，用 `--resolve` 钉源站直连。

## 红线（重要）
只取 metadata/文件头做类别判断；不批量下载受害者图像、不导出 PAN/CVV 原文，
仅记录"可读"与类别，避免成为二次泄露方。
