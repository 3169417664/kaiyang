# 注册接口「邀请码硬门」的四段校验顺序纠偏（推翻「非空即放行」）

来源：task#236 / finding_id=3370（verdict=verified，status=confirmed）——一次**纠偏性实测**
适用：任何「注册接口带 ReferralCode/inviteCode/Code 两字段」的业务逻辑判读
性质：**负面情报（negative）** —— 这条路不通。打之前先读这条，别把「参数层早退」当成「硬门被绕过」。

## 0. 背景：被推翻的是什么
同目标既有结论称「create_v2 对 ReferralCode 只做非空必填校验，邀请制注册硬门失去实际约束」（定级 medium）。
其判据是：**把假邀请码塞进去，响应从 `400 ReferralCode is invalid.` 推进到了 `400 Code is invalid.`**。

该判据是错的：那一步推进只发生在**参数存在性层（①②）之间**，第 ③ 步的邀请码真实存在性硬门从未被绕过。
若按错结论继续推进（例如据此认为已可自助注册，再与「6 位重置码」链串联声称可达账号接管），
会把一条**不存在**的验证路径写进报告，并让规划者取消对唯一真实缺口（一枚有效 ReferralCode / 一个已注册账号标识）的投入。

## 1. ★正确的四段校验顺序（本条的判据核心）

```
① ReferralCode 非空（缺失 / 空串 → 400 "ReferralCode is invalid."）
② Code      非空且长度 ≤6（否则 → 400 "Code is invalid."）
③ ReferralCode 真实存在性  ← ★硬门，无效即 9999 "valid invication or referral code"
④ Code 的值校验（与账号绑定的邮箱验证码比对）
```

**关键**：② 的 `Code is invalid.` 是**参数层早退**，与邀请码是否存在完全无关。
它只看「有没有值 + 长度够不够」，连字符集都不校验。这正是被误读为「邀请码关被放过」的那一档。

## 2. 前置
- 一个可读收件邮箱（一次性邮箱域可用；本次为存量 mail.tm 账号）
- python3 + `requests` + `ddddocr`（4 位图形码）+ curl
- **必须直连**：`curl --noproxy '*'` 或 `requests` `trust_env=False`；走平台 mitm 代理会 TLS 失败 ⇒ 全阴性假结论
- 一条假邀请码（12~32 位随便什么），**不要**去打真实用户

## 3. 步骤：先拿一枚真实邮箱验证码（保证第 ④ 步不是瓶颈）

```bash
H='https://<TARGET_HOST>'          # 三个通道任选，行为一致：CDN 分支域 / 源站直连 / www 主域

# ① 取图形码（响应体可能带 UTF-8 BOM，先 lstrip('\ufeff') 再 json 解析）
curl -sk --noproxy '*' "$H/api/v1/vcode/image" -o img.json -D hdr.txt
# 期望：200，{"errcode":0,"data":{"key":"<一次性 key>","image":"data:image/png;base64,..."}}

# ② ddddocr 识别 4 位数字（两轮稳定同值即可信）
python3 - <<'PY'
import json, base64, ddddocr
d = json.loads(open('img.json', encoding='utf-8-sig').read())
png = base64.b64decode(d['data']['image'].split(',', 1)[1])
print(ddddocr.DdddOcr(show_ad=False).classification(png))
PY

# ③ 发码（JSON 体；method=2 表示邮箱）
curl -sk --noproxy '*' -X POST "$H/api/v1/vcode/signup" \
  -H 'Content-Type: application/json' \
  -d '{"Account":"<自控邮箱>","RegionCode":"+1","method":2,"ImgCode":"<OCR值>","ImgKey":"<key>"}'
# 期望：200 {"errcode":0}
# 若回 {"errcode":9999,"errmsg":"Please don't send verification code too frequently (code: 1003)"}
#   ⇒ 换一个账号立即成功 ⇒ ★限流键是账号，不是 IP/设备
```

```bash
# ④ 去邮箱取真码
curl -s "https://api.mail.tm/messages" -H "Authorization: Bearer <mail.tm token>"
# subject 形如 "Verification code: 123456"，发件人与 createdAt 应与发码时刻精确对应
```

## 4. ★决定性请求：真码 + 任意非空假邀请码

```bash
curl -sk --noproxy '*' -X POST "$H/api/v1/account/create_v2" \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode "Name=<自控邮箱>" \
  --data-urlencode "Password=<Pwd>!1" \
  --data-urlencode "ConfirmPassword=<Pwd>!1" \
  --data-urlencode "RegionCode=+1" \
  --data-urlencode "ReferralCode=XXXXXXXXXXXXXXXX" \
  --data-urlencode "Code=<真码>"
# 缺陷成立 / 硬门在位：{"errcode":9999,"errmsg":"Registration failed. Please make sure to use valid invication or referral code."}（约 107B）
# 若回 errcode 0 ⇒ 才说明邀请码关真的被绕过
```

**证伪读法 A（非空即放行）**：把 `Code` 换成 `000000`（错码），响应**逐字节相同**（同 107B 同一文案）
⇒ 邀请码校验与验证码值无关，且发生在验证码值校验之前。这一步就足以推翻「非空即放行」。

## 5. 完整矩阵（钉死顺序）——照着跑一遍就能定论

| # | ReferralCode | Code | 期望响应 | 说明 |
|---|---|---|---|---|
| A | 任意非空 | 真码（6 位） | 200 / 107B / 9999 | ★硬门在位 |
| B | 缺失 | 真码 | 400 / 51B / "ReferralCode is invalid." | 第 ① 段 |
| C | `""` 空串 | 真码 | 400 / 51B / 同上 | 第 ① 段 |
| D | 任意非空 | 缺失 | 400 / 43B / "Code is invalid." | 第 ② 段 |
| E | 任意非空 | `000000`（错码） | 200 / 107B / 9999，与 A 逐字节相同 | ★决定性 |
| F | 任意非空 | `1234567`（7 位） | 400 / 43B / "Code is invalid." | 第 ② 段（长度门） |
| G | 任意非空 | `12345` / `abcdef` / `000000` | 200 / 107B / 9999 | ②只校验非空+≤6，不校验字符集 |

## 6. 穷尽绕过尝试（全部证否，说明这不是「没试够」）

| 手法 | 结果 |
|---|---|
| 键名大小写 7 变体（全 Pascal / 小驼峰 / 混搭 / 全小写 / JSON 体两种） | 全部 200 / 107B 同一 9999 ⇒ 模型绑定不区分键名大小写，无分叉 |
| 空白类 ReferralCode：1 空格 / 4 空格 / tab / 换行 | 全部 400 / 51B ⇒ 服务端 trim 后判空，无 trim 缺陷 |
| NUL（`%00`） | 200 / 107B，非空但不绕过 |
| 超长：1000 / 10000 字符 | 200 / 107B，无截断、无异常 |
| 重复键污染：`ReferralCode=假&ReferralCode=`、`ReferralCode=&ReferralCode=假`、`Code=000000&Code=<真码>` | 取**最后一个值**，无解析错位可利用 |
| 6 种格式假码（12 位小写字母数字 / 10 位数字 UID 形 / 12 位大写 / 6 位短码 / 32 位长码 / 纯零） | 全部 200 / 107B ⇒ 邀请码**无格式前置校验**，一律走查库 |
| 单通道伪影 | 三条通道（CDN 分支域 / `--resolve` 源站直连 / www 主域）逐字节一致；同一 Code 二次重发仍 107B（码未被消费） |
| 配置侧旁证 | `GET /api/v1/config` → `numReferralLevels=0`、`vip.inviteBonus=0.0`、`vip.referralBonus={}`、`signupEnabled=true`、`signupVCodeRequired=true` ⇒ 邀请体系业务上未启用/零奖励，但**创建账号仍强制要求一枚真实存在的邀请码** |

## 7. 失败常见原因

| 现象 | 原因 |
|---|---|
| 所有请求 code=000 / TLS EOF | 走了本机或平台代理，必须 `--noproxy '*'` |
| 图形码识别不出来 | 响应体带 UTF-8 BOM，未用 `encoding='utf-8-sig'` 或未 `lstrip('\ufeff')`，导致 key 取空 |
| 发码回 1003 | 该账号在冷却期，换账号即可（限流键是账号） |
| 一直 400 "Code is invalid." | Code 为空或长度 >6，还没走到硬门 |
| 一直 9999 | 正常：邀请码不存在，硬门生效 |
| 突然 errcode 0 | 邀请码真存在（或该站改了逻辑），此时才可继续往下推 |

## 8. 这条对后续规划的意义
- 唯一真实缺口是：**一枚有效 ReferralCode** 或 **一个已注册账号标识**。别在「绕过邀请码」上继续投入。
- 判读纪律：**先看响应体长度与文案是否逐字节相同**，再看错误码。同码不同段（43B / 51B / 107B 三种长度）是分段早退的强特征。
- 同类接口通用形态：`{必填字段} → {参数格式} → {存在性/唯一性查库} → {凭据值校验}`，任何「错误文案前移」都不等于「硬门被绕过」。