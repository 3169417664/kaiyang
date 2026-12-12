# JeecgBoot api-docs 经无关品牌域 / 第二 vhost 非预期暴露

## 0. 结论

同一套 JeecgBoot 3.9.3 后台，除了登记的主域 `admin.dkfvtg.cn`，还挂在两个"非预期"入口上：

| 入口 | 协议 | /jeecgboot/v3/api-docs |
|---|---|---|
| `a73.hkunvq.cn`（无关品牌域） | https | 200 / 506944B |
| `web.dkfvtg.cn`（第二 vhost） | http | 200 / 506944B |

两份规范内容一致：**OpenAPI 3.0.1，757 paths / 851 operations / 252 schemas**。

说明：管理面的封堵只按主域/主 vhost 配了，**Host 维度没有全量覆盖**；
"这个域名跟我们业务无关，所以打不到后台"这个假设在本例不成立。

> 本条只主张「非预期管理面暴露 + 文档面泄露」。
> 它不构成鉴权绕过（受保护叶仍然 401），也不主张已取得后台权限。

## 1. 前置条件

- 目标为 JeecgBoot 3.x（本例 3.9.3），真实 API 前缀 `/jeecgboot`。
- 零账号 / 零 Cookie / 零 Token。
- `curl -sk --noproxy '*'` 直连（走平台代理会被改写或 TLS 中断）。
- 一个阴性基线：同一应用任一受保护叶应回 `401 / 93B {"code":401,"message":"token为空!"}`。

## 2. 复现

```bash
# ① 主判据：两台非预期 vhost 各来一发
curl -sS -k --noproxy '*' -o a73.json -D a73.hdr \
  -w 'a73 %{http_code} %{size_download}\n' \
  "https://a73.hkunvq.cn/jeecgboot/v3/api-docs"

curl -sS -k --noproxy '*' -o wd.json -D wd.hdr \
  -w 'web %{http_code} %{size_download}\n' \
  "http://web.dkfvtg.cn/jeecgboot/v3/api-docs"

md5sum a73.json wd.json
# 本例：200 / 506944B / 两份 md5 相同
```

```bash
# ② 规模解析（判据量化）
python3 - <<'PY'
import json
d = json.load(open('a73.json'))
print('openapi =', d.get('openapi'))
print('paths   =', len(d['paths']))
print('ops     =', sum(len(v) for v in d['paths'].values()))
print('schemas =', len(d.get('components', {}).get('schemas', {})))
PY
# 本例：3.0.1 / 757 / 851 / 252
```

```bash
# ③ 阴性基线（证明不是整站无鉴权）
curl -sS -k --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' \
  "https://admin.dkfvtg.cn/jeecgboot/sys/user/list?pageSize=1"
# 期望 401 / 93B
```

## 3. 如何发现这类第二入口

1. 前端 `/_app.config.js`（或打包产物）里的 `VITE_GLOB_API_URL` / `apiBase`。
2. 证书 SAN + CT 反查（`crt.sh/?q=%25.<主域>`）：同一张证书常覆盖多个业务域。
3. FOFA/测绘：`body=` 同款 SPA 骨架、`icon_hash=` 同图标，能捞出"看起来无关"的域名。
4. 同 IP 多 Host 轮询：Host 字典 = 证书 SAN + 同注册人域名 + 已知品牌域名。
5. 反向：先从 api-docs 里的 `servers`/`host` 字段反推部署拓扑。

## 4. 判据表

| 观测 | 结论 |
|---|---|
| 200 / 506944B / openapi 3.0.1 | 文档面完整暴露 |
| 两份 md5 相同 | 同一后端构建，同一套接口 |
| 200 但 < 10KB 且 text/html | 命中 SPA 兜底，不是 api-docs |
| 401 / 93B | 该 vhost 有鉴权（换下一个候选） |
| 403 / 40B 一类网关文案 | 该入口被前置封堵 |

## 5. 失败常见原因

1. 前缀写错（`/jeecg-boot`、`/api` 都会落到 SPA 兜底）。
2. 只测了主域，没做 Host 维度的横向候选（本条核心就是这一点）。
3. 走代理导致 body 被改写/截断，解析 json 失败。
4. `api-docs` 被网关按 UA 拦（换桌面 Chrome UA 复测）。

## 6. 与同 app 其它条目的关系

同一套 JeecgBoot 的其它面各自独立成条，本条不重复：

- `jeecgboot-3.9.3-mlogin-no-captcha-username-oracle`（登录叶免验证码 + 枚举）
- `jeecgboot-checkonlyuser-phonelogin-dual-oracle`（用户名/手机号注册状态）
- `jeecgboot-advert-counterlogin-no-captcha-username-oracle`（advert 第二登录叶）
- `jeecgboot-advert-apicallback-shiro-anon-mybatis-sqlexception`（advert anon 叶 SQL 异常）
- `jeecgboot-thirdlogin-render-type-unvalidated-justauth-except`（thirdLogin anon 段）
- `jeecgboot-login-lock-bucket-case-sensitive-username-bypass`（锁定分桶绕过）

## 7. 检索词

JeecgBoot、3.9.3、api-docs、v3/api-docs、OpenAPI 3.0.1、swagger、757 paths、
多 vhost、第二 vhost、无关品牌域、Host 隔离、管理面暴露、非预期暴露、recon