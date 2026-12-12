# KimTV 开发环境 api-dev.kimtv.net 未鉴权 OpenAPI 全量暴露

## 结论
api-dev.kimtv.net（A=14.225.253.233，VNPT 河内 IDC，PTR vdc-hn01.vnn.vn）作为独立开发环境源站，未对 Springdoc 文档与 actuator 做任何鉴权：
- `GET /v3/api-docs` → 200，312573B，OpenAPI 3.1.0，`info.title=KimTV WebAPI`，`paths` 332 条
- `GET /swagger-ui/index.html` → 200，734B，交互式试调页面公开
- `GET /actuator/health` → 200，`{"status":"UP"}`
- 鉴权模型：`components.securitySchemes.token = {type: apiKey, in: header, name: token}`

生产栈与开发栈不同：生产 155.102.77.x 前置 `Server: ESA 521`（阿里云 ESA/CDN），开发环境 14.225.253.233 裸源站直出，因此从生产主域看不到这个面。

## 前置条件
1. 能解析 api-dev.kimtv.net（A=14.225.253.233）；DNS 不通用 `--resolve` 硬绑，保持 SNI 与 Host 一致。
2. 零凭据，不需要 Cookie / token / 任何 header。
3. 执行机有系统代理时必须 `--noproxy '*'`，否则 `--resolve` 被忽略、请求走代理到别处，判定失真。

## 主机名怎么来的
crt.sh 按 `%.kimtv.net` 查证书 SAN，直接列出同族环境主机：
```
admin-dev.kimtv.net
api-dev.kimtv.net
dev.kimtv.net
m-dev.kimtv.net
ws-dev.kimtv.net
```
再逐个解析，A 记录全部落在 14.225.253.233，与生产完全不同网段 → 判为开发环境独立源站。

## 复现步骤
```bash
T=api-dev.kimtv.net
IP=14.225.253.233
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36'

# 1) 拉全量契约（命中判据）
curl -sk --noproxy '*' -A "$UA" \
  --resolve $T:443:$IP \
  https://$T/v3/api-docs -o spec.json \
  -w 'HTTP %{http_code} size=%{size_download}\n'
# 期望：HTTP 200 size=312573

# 2) 解析确认
python3 - <<'PY'
import json
d=json.load(open('spec.json'))
print('openapi =', d['openapi'])
print('title   =', d['info']['title'], d['info']['version'])
print('paths   =', len(d['paths']))
print('secSchemes =', d['components']['securitySchemes'])
PY
# 期望：openapi=3.1.0 / KimTV WebAPI 1.0.0 / 332
#       {"token":{"type":"apiKey","name":"token","in":"header"}}

# 3) Swagger UI 公开
curl -sk --noproxy '*' --resolve $T:443:$IP https://$T/swagger-ui/index.html -w '\nHTTP %{http_code} size=%{size_download}\n'
# 期望：200 / 734B / <title>Swagger UI</title>

# 4) actuator 存活信息
curl -sk --noproxy '*' --resolve $T:443:$IP https://$T/actuator/health -w '\nHTTP %{http_code}\n'
# 期望：200 {"status":"UP"}
```

## 判据与对照（关键，别把 catch-all 当漏洞）
| 请求 | 期望 | 意义 |
|---|---|---|
| GET /v3/api-docs | 200 / 312573B / paths=332 | 命中 |
| GET /zzq9xrand | 200 / 121B / `{"status":"fail","result":null,"errorCode":500,"errorMsg":"Server error, please try again later"}` | 阴性对照，未注册路由通用兜底 |
| GET /login/v2/get-login-info | 200 / 167B / `{"errorCode":400,"errorMsg":"Required request parameter 'type' ..."}` | 阳性对照，文档与实际实现一致 |
| POST /v2/match/list `{}` | 200 / `{"status":"success","result":[],...}` | 阳性对照，业务路由真在跑 |

体积 312573B vs 121B 明确分档 → 不是"整站同一兜底页"，文档真实存在。

## 失败时的常见原因
- **走代理**：`--resolve` 不生效，请求落到代理/CDN，回 4xx 或别的页面 → 必须 `--noproxy '*'`。
- **只打生产主域**：www.kimtv.net 走 ESA 521，无此端点；必须打 dev 源站。
- **SNI/Host 不一致**：用 IP 直连不带 `--resolve`/Host 会命中默认 vhost 或 TLS 名不匹配 → 一定成对绑定。
- **DNS 污染/解析失败**：先 DoH 拿 A 记录再 `--resolve`。
- **把 121B 兜底当成功**：只看状态码会被 200 骗，要看 body 体积与 JSON 结构。

## 拿到文档之后的用法（接口字典）
```bash
python3 -c "import json;d=json.load(open('spec.json'));print('\n'.join(sorted(d['paths'])))" > routes.txt
grep -Ei 'login|register|sms|email|code|password|reset' routes.txt
grep -Ei 'recharge|deposit|withdraw|balance|order|pay' routes.txt
grep -Ei 'upload|file|avatar|kyc' routes.txt
```
- 注册 / 短信·邮箱验证码 / 改密：验证码下发与校验是否分离、是否有固定验证码、是否有枚举回显。
- 充值 / 提现：金额与订单号参数、是否服务端二次校验、是否有回调。
- 上传：Content-Type 与后缀校验、落盘路径是否公开可读。
- DTO：从 `components.schemas` 直接抄必填字段与类型，省掉爆破字典的猜测成本。
- 鉴权统一走请求头 `token`，可先用该开发环境自建账号拿 token 再横向验证同族站点。