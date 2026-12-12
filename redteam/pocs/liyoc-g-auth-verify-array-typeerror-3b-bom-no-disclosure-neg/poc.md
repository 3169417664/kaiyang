# 已证否：数组入参触发 PHP fatal，但不产生任何信息回显

目标：`/main/misc-functions/g-auth-verify.php`（匿名可达的调试脚本）
结论定位：**错误处理缺陷 + 匿名调试脚本暴露（low）**，不构成 info-expose / 路径泄露 / 代码执行。

## 1. 为什么值得记住这条
数组型入参触发未捕获异常，在 `display_errors=On` 的 PHP 站上是白送绝对路径 + 栈帧（参见 kb#29156 / kb#28188 / kb#526 那一类打法）。
在**本站**这条**不成立**，但其差分本身是稳定的字节级探针：3B vs 20B 能精确告诉你「脚本是否在 echo 之前就死了」。

## 2. 前置
- 零账号 / 零 Cookie / 无会话
- 单发间隔 ≥3.2s；出口固定且干净（Cloudflare 边缘对连发、频繁换 IP 敏感）
- `curl -sk --noproxy '*'`（走代理会改变出口与 XFF，结论失真）

## 3. 复现（六发，含两组阴性对照）
```
H=https://my.liyoc.com/main/misc-functions/g-auth-verify.php

GET                                           → 200 | 20B | sha 3a5c3d89afaebc79
                                                正文 = EF BB BF + "❌ Invalid code."      ← 基线
POST code=1                                   → 200 | 20B | sha 3a5c3d89afaebc79          ← 字符串阴性对照
POST code[]=1                                 → 200 |  3B | sha f1945cd6c19e56b3          ← 主判据
                                                正文 = EF BB BF（仅 BOM）
POST code[0]=1                                → 200 |  3B | sha f1945cd6c19e56b3
POST code[k]=1                                → 200 |  3B | sha f1945cd6c19e56b3          ← 排除偶发
POST zzz[]=1                                  → 200 | 20B | sha 3a5c3d89afaebc79          ← 参数名阴性对照

$ xxd 主判据.body
00000000: efbb bf                                                   ← 3 字节，无其他内容
$ xxd 基线.body
00000000: efbb bfe2 9d8c 2049 6e76 616c 6964 2063 6f64 652e      ← BOM + "❌ Invalid code."
```

## 4. 机理
源码（zip 内已泄露副本，`main/misc-functions/g-auth-verify.php:17,20`）：
```php
$code  = $_POST['code'] ?? '071784';
$totp->verify($code);      // spomky-labs/otphp 11.3.0 TOTP::verify(string $code)
```
数组传入 → `TypeError`（未捕获）→ PHP fatal。
文件头的 BOM 在 fatal 之前已经输出，所以响应体只剩 `EF BB BF`；后续 `echo "❌ Invalid code."` 根本没执行。
这也解释了为什么「只有 code 参数是数组」才分叉，`zzz[]=1` 无效。

## 5. 为什么不是信息泄露（逐条证否）
| 期望的泄露 | 实测 | 结论 |
|---|---|---|
| `TypeError` 文案 / Stack trace | 响应仅 3B，无任何文本 | display_errors 关闭 |
| Web 根绝对路径 `/home/<acct>/...` | 无 | 未回显 |
| 次级回读：`/main/error_log` | `403 | 358B | sha 415ff807` | 与 `/.env`、`/.git` 的 403 同 sha ⇒ 全站统一 URI 名 deny，对存在性无判别力 |
| 根目录 `/error_log` | `403 | 358B | 同 sha` | 同上 |
| 已认证入口外推（`/main/enable-g-auth.php`） | `code=1` 与 `code[]=1` 均 200/16B/同 sha bad4c666 | live 侧无 type 分叉，泄露副本的调用点不可外推 |
| 后缀别名读源码（`connection.php1/.php2/.php5/.php7/.phtml/.phps/.`、`sspc/config.php1`、`save.php1`） | 全 404（16B「File not found.」或 355B Apache 原生） | 干净预言机下无任何 FPM 可接管的别名副本 |

（阳性对照：`/main/connection.php` → 200|0B|sha e3b0c442，证明文件真实存在、只是无输出。）

## 6. 什么时候这条会翻盘
- 某天 `display_errors` 被打开 → 3B 立刻变成 500 + TypeError + `/home/<cpanel账户>/...`，此时按常规「数组参数打报错页」打法直接取路径与源码行号。
- 同目录若出现可下载的错误日志（当前被统一 deny 封死，不是不存在）→ fatal 写入的绝对路径可回读。
- 目标换到别的 PHP 站：这套三发（基线 / 字符串 / 数组）+ 一个无关参数名阴性对照，是判断「引擎级错误能否落到响应体」的最短路径，值得先跑一遍。

## 7. 影响
匿名调试脚本在线（同时硬编码 TOTP secret，见 kb#28806/kb#28776 那条线的实际影响），外加一处未捕获异常。
但本条**不主张**任何信息泄露、代码执行或会话提升。定级 low。