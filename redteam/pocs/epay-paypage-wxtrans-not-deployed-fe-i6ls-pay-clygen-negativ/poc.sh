# epay paypage/wxtrans 阴性情报：fe.i6ls.com 与 pay.clygen.com

## 一句话

`/paypage/wxtrans`（四形态）在 fe.i6ls.com 与 pay.clygen.com **全部未挂载**；
但同目录 `/paypage/success` 在两站都正常返回真实 epay 业务模板 ⇒ 结论是**文件不存在**，不是 WAF 拦截、不是路由不通。

> ⚠️ **判据已在第二修订中升级**：必须带 `X-Requested-With: XMLHttpRequest` + 同域 `Referer` 才能看到真正的应用层判据（35B），裸 UA 看到的 2020B 只是外层前端兜底。详见 KB 条目 `epay-i6ls-clygen-two-layer-notfound-criterion-ajax-35b-vs-20`。

## 探测矩阵（2026-11-12，task#218 i115096，约 37 发，零 Cookie，串行 ≥3s，--noproxy '*'）

### A. 带 AJAX 头（应用层判据，最可信）

| Host | 路径 | 结果 |
|---|---|---|
| fe.i6ls.com | /paypage/wxtrans?type=transfer&id=zzq_none_9f3a2 | 200 / **35B** / md5 797f3bcde02d20679df645d6efdbf4e2 `{"code":404,"msg":"page not found"}` |
| fe.i6ls.com | /paypage/wxtrans?type=settle&id=99999 | 200 / 35B / 同 md5 |
| fe.i6ls.com | /paypage/wxtrans（无 id，测 L6 exit('No id')） | 200 / 35B / 同 md5，**无 5B "No id"** |
| pay.clygen.com | /paypage/wxtrans.php?type=transfer&id=… | 404 / 35B / 同 md5 |
| pay.clygen.com | /paypage/wxtrans.php?type=settle&id=99999 | 404 / 35B / 同 md5 |

同头对照：随机路径 `/user/zzqnosuchmod9f3a2/zzqnosuchact` 与 `/zzq_none_9f3a2_random` → 200/35B **同 md5**；
**阳性对照** `/gold?out_trade_no=zzq_none_9f3a2` → **200/3077B** md5 6e87d1d5… 真实 HTML 业务页，`/paypage/success` → 200/1322B。
⇒ 路由层完全正常，35B 是有效的"模块级未命中"判据，wxtrans 落在其中。

### B. 裸 UA（外层前端兜底）

| Host | 路径 | 结果 |
|---|---|---|
| fe.i6ls.com | /paypage/wxtrans?type=transfer&id=… | 200 / 2020B / md5 8fe1101234f9a14f39707e58becc61fd `<title>404 - 页面不存在</title>` |
| fe.i6ls.com | /paypage/wxtrans?type=settle&id=99999 | 200 / 2020B / 同 md5 |
| fe.i6ls.com | /paypage/wxtrans.php?type=transfer&id=… | 404 / 2020B / 同 md5 |
| fe.i6ls.com | /wxtrans.php…、/wxtrans | 404・200 / 2020B / 同 md5 |
| pay.clygen.com | /paypage/wxtrans.php?type=transfer&id=… | 404 / 2020B / 同 md5 |
| pay.clygen.com | /paypage/wxtrans?type=transfer&id=…、/wxtrans | 200 / 2020B / 同 md5 |

## 决定性对照（区分「未部署」vs「WAF 拦截」）

```
GET https://fe.i6ls.com/paypage/success     → 200 / 1322B / md5 aa1c0b389e91f158756445b248d14785
GET https://pay.clygen.com/paypage/success  → 200 / 1322B / md5 aa1c0b389e91f158756445b248d14785   ← 逐字节相同
```
正文是真实 epay weui 模板：`<html class="weui-msg">` / `<h2 class="weui-msg__title">订单号不存在</h2>` / `/static/css/weui.min.css` / `/static/js/close.js`。

## ⚠️ 已作废的错误概括（第一修订写过，第二修订撤回）

~~「本组部署 .php 显式后缀一律被 catch-all 吞掉」~~ —— **这条是错的，已作废。**

实测根级 .php 是活的：
- `GET https://fe.i6ls.com/index.php` → **200 / 13975B**（真实首页）
- `GET https://pay.clygen.com/index.php` → **200 / 47B**（业务响应）
- `GET https://pay.clygen.com/api.php` → **200 / 27B** md5 70035b51…（KB 记载的「No Act!」）
- `GET https://fe.i6ls.com/getshop.php`（裸 UA）→ 404/2020B，但带 AJAX 头是 35B ⇒ 文件存在，只是裸 UA 落外层兜底

正确表述：**".php 被吞"只对 `/paypage/` 这一个子目录成立**（success.php / error.php / submit.php / red.php / 随机名.php 全 404-2020B，而同目录无后缀 `/paypage/success` 却 200/1322B），**不外推到站点根级**。这条错误概括若被采纳，会误杀所有针对根级 .php（/getshop.php /gold.php /cashier.php /cron.php）的意图。

## 本组部署的另一个有用事实

两站 404 兜底页 md5 完全一致（8fe11012…）+ success 页完全一致 ⇒ 同一运营方/同一部署镜像，paypage 层结论可在两站间直接套用。

## 未做的动作及理由

意图允许的 `settle.id` 连号 1..8 枚举**未执行**：wxtrans 脚本本体在两 host 都不存在（双判据一致，连 L6 的 5B "No id" 都出不来），枚举只会拿到 8 次同一个 35B，零信息增量。转移/结算数据在此组部署**只能靠后台会话或 DB 权限**读取。

## 复用口径

在 fe.i6ls.com / pay.clygen.com（及同镜像资产）上，先打一发 `GET /paypage/wxtrans?type=transfer&id=<随机串>`（**带 AJAX 头**）：
- 35B / md5 797f3bcd… → 该面不存在，**不要再试**，直接转后台会话或 DB；
- 5B "No id" / 1334B / md5 fd707e9a… → 是 KB 那条弹药（pay.ai-airdrop.com）的环境，按弹药继续；
- 2020B / 8fe11012… → 判据不足，换 AJAX 头重测，别直接下阴性结论。