# 负面情报：epay defend key 不能用来「猜」SYS_KEY

## 结论
`md5(SYS_KEY.$pid.'_'.$trade_no.SYS_KEY)`（即 `getDefendKey()`，经 `/getshop.php?act=captcha_verify` 的 fail-open 零凭据回吐）**是一个纯校验器，不是弱密钥 oracle**。当 SYS_KEY 由 install 随机生成时，用站点派生 / 部署默认 / 站内示例常量做候选枚举在数学上不收敛。

## 实体证据（pay.ai-airdrop.com，2026-11-12）
两组独立靶值（零 Cookie，仅同域 Referer + POST body，200/147B）：

| pid | trade_no | key 中段 32 位（= 靶值） |
|---|---|---|
| 1000 | BB20261112160000SYSA0001 | `9f1b8b84ed9958bb12e0f3ca2d3b0ade` |
| 1001 | BB20261112160000SYSB0002 | `26b0fc8485dfe8090f2c9a8332c849c6` |

300 条候选分层跑完（T1 站内真实常量 19 / T2 通用默认 59 / T3 品牌×后缀 172 / T4 前缀×年份 50）：单靶命中 0、双靶命中 0。

自检证伪：合成 `SYS_KEY='bebei2026'` → 用同一公式反算两组靶值 → 再枚举，两组均精确命中，说明脚本与比对逻辑无误。

## 为什么不可能收敛
`install/index.php` L115：`INSERT INTO pre_config VALUES ('syskey', random(32))`
L24-32：
```php
$seed = base_convert(md5(microtime().$_SERVER['DOCUMENT_ROOT']), 16, 35);
$seed = $seed.'zZ'.strtoupper($seed);
for($i=0;$i<$length;$i++) $hash .= $seed[mt_rand(0, strlen($seed)-1)];
```
- `microtime()` 微秒级，不可穷举；
- PHP 7+ 的 `mt_rand` 每次请求自动随机播种，即使知道安装时刻与 DOCUMENT_ROOT 也复现不出抽取序列；
- 输出空间 ≈ 35^32 量级，字典法无意义。

## 正确做法
要拿 syskey 只能拿**真值**：源码/备份包、`pre_config` 表读点（SQL 注入 / 任意文件读 / DB 直连）、后台 `admin/set.php` 一类明文回显面。不要继续扩字典。

## 判据纪律（沿用）
任何时候用弱候选反推，必须「同一候选在两组不同 (pid,trade_no) 上同时逐字节命中」才算命中；单组命中一律按碰撞丢弃（32 位空间下单组偶然命中的概率虽低，但对照成本极低，没理由省）。