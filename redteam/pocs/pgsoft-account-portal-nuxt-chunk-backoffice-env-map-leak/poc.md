# PG Soft 系 Account 前台门户 Nuxt chunk 泄露 Back Office / 白标环境矩阵

## 一、现象

`https://public.<operator-domain>/login/` 是一个无需认证的 Nuxt SSR「PGSoft Account」账户门户：

```
HTTP/2 200
content-length: 13433
<title>PGSoft Account - prod_asia</title>
<meta content="3.4.1.2" name="version">
<script>window.__NUXT__={layout:"default",data:[{env:"prod_asia"}]}</script>
```

其 `/login/_nuxt/` 下的公开静态 chunk 内，把运营商后台（Back Office）入口与整套白标/开发环境域名映射写死为明文配置对象。零账号、零 Cookie、零 Token 可取。

## 二、复现步骤

```bash
# 0) 前置：本机挂代理/代理池时必须 --noproxy '*'（python: requests.Session().trust_env=False），
#    否则代理页会造成假 200 / TLS 失败。
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36'
HOST=public.<operator-domain>        # 本例 public.pgf-asqb7a.com

# 1) 定性：确认 Nuxt 门户 + 版本/env
curl -sk --noproxy '*' -A "$UA" -o login.html \
  -w 'code=%{http_code} size=%{size_download}\n' "https://$HOST/login/"
grep -oE '<title>[^<]*</title>|<meta content="[0-9.]+" name="version">' login.html
grep -aoE '__NUXT__=\{.{0,200}' login.html
# 期望：200 / 13KB 级 / title 含 Account / version=x.y.z.w / env=prod_asia

# 2) 从页面现取真实 chunk 名（构建号会变，绝不硬编码 hash）
grep -oE '/login/_nuxt/[A-Za-z0-9._-]+\.js' login.html | sort -u

# 3) 批量下载 chunk（本例两个关键 chunk）
curl -sk --noproxy '*' -o c13.js "https://$HOST/login/_nuxt/13.9cc9bc30faaf407754ce.js"
curl -sk --noproxy '*' -o c15.js "https://$HOST/login/_nuxt/15.19bdf08dd12c75a5df6b.js"

# 4) 核心判据：grep 后台地址与环境域名
grep -aoE 'Back Office|pgb-st\.com|pg-qa-bo\.com|pgf-st\.com|pg-qa-fe\.com|pg-nmga\.com|pgwhois\.com|pgsoft-dev\.com|web-api/login[0-9]*/' c13.js c15.js
```

## 三、实测观察到的泄露内容（2026-11-14，prod_asia v3.4.1.2）

生产环境 chunk（`13.*.js`）：

```js
{name:"PG Back Office", path:"https://www.pgb-st.com/#/?code=Pocket%20game"}
api:"https://api.*/web-api/login/"
gameDomain:"//m.pgf-st.com/"
webAppDomain:"//public.pgf-st.com/"
appDomain:"//app.pgf-st.com/"
```

QA 环境 chunk（`15.*.js`）：

```js
path:"https://www.pg-qa-bo.com/#/?code=Pocket%20Game"
api:"https://api.*/web-api/login1/"
gameDomain:"//m.pg-qa-fe.com/"
```

汇总泄露面：

| 类别 | 观察到的值 |
|---|---|
| 生产 Back Office | `https://www.pgb-st.com/#/?code=Pocket%20game` |
| QA Back Office | `https://www.pg-qa-bo.com/#/?code=Pocket%20Game` |
| 生产白标域 | m.pgf-st.com / public.pgf-st.com / app.pgf-st.com / api.* |
| QA 白标域 | m.pg-qa-fe.com / api.*（login1 路径区分） |
| 其他环境域名 | pg-nmga.com / pgwhois.com / pgsoft-dev.com / hz-dev、hz-qa-fe.com 等（m/public/app 三组 × 多种登录路径） |

## 四、存活确认（仅 DNS，超出授权范围不要再发 HTTP）

```
www.pgb-st.com    -> 104.19.162.37, 104.19.163.37
www.pg-qa-bo.com  -> 210.19.36.78
```

## 五、判据与边界

- **成立判据**：匿名 GET `/login/` 返回 200 且为 Nuxt 壳；`/login/_nuxt/*.js` 匿名 200 且正文出现 `Back Office`、`pgb-st.com`/`pg-qa-bo.com`、`web-api/login` 等字面量。
- **不成立/已修复**：chunk 里只有占位常量、或配置改为运行时接口下发、或 chunk 不再公开。
- **失败常见原因**：① 走代理拿到代理页（假 200）；② 硬编码 chunk hash（构建号变更后 404）；③ 只看 HTML 不拉 chunk（配置不在首屏 HTML 里）。
- **性质**：泄露的是后台**入口地址**，不是凭据。价值在于为后续 `/web-api/login/*` 类攻击面（口令爆破、resetPassword 未授权重置等）提供精确入口与环境枚举，测试须严格限定在授权范围内。