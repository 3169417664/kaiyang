# api-test.upay.ink 匿名 Swagger 2.0 规格暴露（118 路径 / 86 DTO）

> 同目标其他面：kb#29072（/open/auth/* Turnstile 未校验）、kb#29087（商户 appId 存在性 oracle）、kb#29133（/open/order/create 零验签写面）、kb#29083（/open/auth/email 匿名发码）、kb#29131（order/submit 未注册，negative）。
> 本条的价值是**把上述盲测变成按表打**。

## 原理
`swag`/`go-swagger` 生成的 docs 路由（`/swagger/doc.json`、`/swagger/index.html`）在测试环境被注册且**无任何鉴权中间件**，
生产环境未注册。规格里虽然没有数据，但它是**完整的暴露面地图 + 字段契约**：

- 118 条路径（其中 29 条在既有全部前端 bundle / docs 清单里都没有）；
- 86 个 `dto.*` 定义，把 `LoginReq/LoginResp(accessToken,refreshToken)`、`MerchantCreateReq(appSecret,password,rePassword,dangerousErcAddress,...)`、
  `WithdrawBatchKeyUpdateReq(key)`、`GoogleAuthUpdateReq(googleKey)` 的字段名、类型、`required`、`maxLength/minLength` 全列出来；
- `entity.Equal | Like | Range | Sort` 说明查询语言的操作符族（据此判断哪些参数可拼接注入探针）。

⇒ 后续不需要「逐层补字段看报错」，一次就能构造合法请求。

## 前置条件
- 目标为 Go gin + swag 风格 API（404 body 恰好是 `404 page not found` 18 字节）。
- 零凭据：无 Authorization / Cookie / appId / signature / X-Captcha-Result。
- `curl --noproxy '*'` 直连（走 mitm 代理会改写/不录制）。

## 复现（四步，含基线校准与 prod 对照）
```bash
T='https://api-test.upay.ink'; P='https://api.upay.ink'
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# ① 404 基线（判「不存在」的精确形态，后面全靠它区分真假）
curl -sS -k --noproxy '*' -A "$UA" -D- "$T/zzqq-root-nonexistent" -o b.txt
wc -c < b.txt; md5sum b.txt
#   期望 18 字节 / md5 53af239ee5d3e261545dededcb6ffd57 / 正文 "404 page not found"

# ② 阳性基线（证明边缘与源站健康，排除后续 200 是拦截层伪造）
curl -sS -k --noproxy '*' -A "$UA" "$T/v1/api/open/systemconfig/list"
#   期望 200 / 146B / x-result-code: 1 / {"code":"1","message":"success","data":[{"name":"siteName",...}]}

# ③ 主证据：规格 + UI
curl -sS -k --noproxy '*' -A "$UA" -D- "$T/swagger/index.html" -o ui.html
head -c 120 ui.html     # <!DOCTYPE html><html lang="en"><head><meta charset="UTF-8"><title>Swagger UI</title>
curl -sS -k --noproxy '*' -A "$UA" -o swagger.json "$T/swagger/doc.json"
python3 - <<'PY'
import json
d = json.load(open("swagger.json"))
print(d.get("swagger"), len(d["paths"]), len(d.get("definitions", {})), d.get("securityDefinitions"))
PY
#   期望 2.0 118 86 None

# ④ prod 对照（证明是 test 环境独有配置）
curl -sS -k --noproxy '*' -A "$UA" --resolve api.upay.ink:443:18.245.86.43 \
  -o p.txt -w '%{http_code} %{size_download}\n' "$P/swagger/doc.json"
md5sum p.txt     # 期望 404 / 18 / md5 53af239e（与 ① 逐字节相同）
```

## 判据表
| 现象 | 结论 |
|---|---|
| `404/18B/text-plain` `404 page not found` 作为基线 | gin 默认 404，可用于区分「未注册」与「业务拒绝」 |
| `/swagger/doc.json` 200 + `{"swagger":"2.0","paths":{...}}` | 规格匿名可读，成立 |
| `/swagger/index.html` 200 + `<title>Swagger UI</title>` | 配套 UI 也开放 |
| prod 同路径 404 且 md5 与基线一致 | 仅 test 环境配置问题 |
| 200 但正文为 HTML/SPA | 非 Swagger（回落页），判据不成立 |
| 规格中 `securityDefinitions` 非空且强制 | 仍算泄露（路由与 DTO 已暴露），但严重度降低 |

## 使用规格的正确姿势（别踩的坑）
1. **规格 ≠ 实装集**：既有清单 13 条不在规格内、其中 4 条实测 404，说明规格是「全集」。
   拿到 118 条后必须逐条实测，不能直接当可用路由。
2. 先挑 **management/write** 面（admin/agent/merchant/rolepermissionrelation/withdrawbatch）做**无副作用**探测
   （用不存在 id、空体、故意缺字段看校验分支），不要直接创建数据。
3. 用 `definitions` 里的 `required/maxLength` 一次补齐字段，避免「补一个字段看一次报错」的低效循环。
4. `entity.Equal|Like|Range|Sort` 说明存在通用查询语言 → 后续参数注入/越权过滤面优先从这些字段试。

## 失败常见原因
1. 域名解析漂移（CloudFront/CF 多边缘）→ 用 `--resolve host:443:<边缘IP>` 固定选路。
2. 走代理 → 响应被改写或超时。
3. 把 `/swagger/doc.json` 404 当「不存在该功能」→ 换 `--resolve` 到其它边缘/源站再试。
4. 把规格里的路由当已实装 → 直接误报「未授权可访问管理接口」。
5. 忽略 `securityDefinitions=null` 的含义 → 规格自身没声明鉴权，不代表业务层没鉴权。

## 影响与边界（诚实）
- 泄露内容：**路由表 + DTO 字段契约 + 查询操作符族**。grep 全文件：源码路径 0、`/home/` `/root/` 0、
  DSN（mysql/postgres/redis/mongo）0、`AKIA[0-9A-Z]{16}` 0、definitions 无 example/default 实值。
- ⇒ 是**暴露面地图泄露**而非数据泄露，本身不构成接管；须配合后续利用才有实际影响，故定 medium。
- 未做：未按规格批量打 118 条路由（超出授权预算），未创建/修改任何数据。