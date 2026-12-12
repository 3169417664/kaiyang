# Next.js 后台 SPA：/admin 匿名可达、角色校验仅在前端、chunk 泄露全部模块路径

## 一、结论

- `/admin` 与 `/admin/*` 是**真实注册的 Next.js 页面路由**（不是 404 兜底外壳）；
- **页面层零角色校验**：匿名与普通 USER 请求同一路径返回**逐字节相同**的响应，不重定向、不 403；
  权限判断只由浏览器端 `useRequireAdmin` 完成：
  `o&&a&&e?.role==="ADMIN"?e:null`，不满足则 `i.replace("/login?redirect=...")` 或 `i.replace("/")`；
- 首屏**不含任何 SSR 业务数据**（纯客户端渲染空壳），所以拿不到后台数据；
- 公开静态 chunk 明文泄露 **19 个后台模块路径**与完整授权模型 → 后台功能面被精确点名；
- 真实数据仍由 `/api/admin/**` 拦截（`403 / 42B / 10003`），故定级 **low**（情报泄露）。

价值在于：把后台模块清单精确化（其中 `swap-records` / `txid-reviews` / `price-protection` /
`upstream` / `agents` 五个模块名此前从未出现在任何 API 面测试中），并自证
「后台是前端壳、真闸在 /api/admin」这一结构性结论——后续应把力气全部投到 `/api/admin/**` 的鉴权实现上。

## 二、前置条件

- 零账号 / 零 Cookie 即可完成第 1/2/3/4 步；
- （可选）一个自建普通用户会话用于双态对照，`POST /api/auth/login {"account":"<USER>","password":"<PWD>"}`
  取 `auth_token` Cookie（本例为自建账号，role=USER）；
- 任意 curl 8.x；目标 443 与源站端口均可达时第 5 步一并做；
- 全程只读 GET。

## 三、复现步骤

### 0) 错误候选路径基线（先立负控，别把 404 外壳当宝）

```http
GET /manage HTTP/2
Host: <target>
Accept: text/html
```

```
HTTP/2 404，11424 B，响应内含 "_not-found"
```

`/backend` `/console` `/dashboard` `/system` 同样 404/11424B，且是同一份外壳
（md5 `d7af1cd5...`）→ 这几个候选都不存在。

### 1) /admin 是真路由

```http
GET /admin HTTP/2
Host: <target>
Accept: text/html,application/xhtml+xml
X-Requested-With: XMLHttpRequest
```

```
HTTP/2 200，12056 B
RSC payload: "c":["","admin"]
grep '_not-found' = 0 命中
```

### 2) 页面层零角色校验（匿名 vs USER 双态）

```bash
curl -sS --noproxy '*' -o user.html "https://<target>/admin/dashboard" -H "Cookie: auth_token=<自建USER>"
curl -sS --noproxy '*' -o anon.html "https://<target>/admin/dashboard"
md5sum user.html anon.html
# → 两发均 200 / 12764 B，md5 同为 53f4fead...
```

`/admin/orders`（12513B，md5 `0a05a96e...`）、`/admin/users`（12511B，md5 `14ade621...`）
同样双态逐字节相同。

首屏业务字段 grep（`card_key|redeem|txid|order_no|"data":[|余额|2026-`）**全部 0 命中**
→ 纯客户端渲染空壳，没有任何 SSR 数据。

### 3) 从公开 chunk 提授权模型与模块清单

`/admin` 与 404 外壳的 chunk 差集只有两个：

- `/_next/static/chunks/<hash1>.js`（296B）：页面组件仅 `useEffect(()=>{e.replace("/admin/dashboard")})`，纯跳转；
- `/_next/static/chunks/<hash2>.js`（25452B，匿名 200）：
  - 授权实现 `useRequireAdmin`：`e?.role==="ADMIN"?e:null`，否则 `replace("/login?redirect=...")`
    → **角色校验完全在浏览器 JS 里**；
  - 19 条后台菜单路径：
    `/admin/dashboard`、`/admin/categories`、`/admin/products`、`/admin/card-keys`、
    `/admin/orders`、`/admin/refunds`、`/admin/price-protection`、`/admin/upstream`、
    `/admin/users`、`/admin/agents`、`/admin/payment-channels`、`/admin/site-config`、
    `/admin/popups`、`/admin/risk`、`/admin/txid-reviews`、`/admin/redeem-logs`、
    `/admin/swap-records`、`/admin/operation-logs`；
  - 无绝对外部 URL / baseURL / NEXT_PUBLIC → admin SPA 与主站同源，不存在第二套后端。

### 4) 源站直连不能绕过

```http
GET http://<ORIGIN_IP>:<PORT>/admin HTTP/1.1
Host: <target>
X-Requested-With: XMLHttpRequest
X-Forwarded-For: 10.x.x.x
Cookie: auth_token=<自建USER>
```

```
HTTP 200 / 12056 B / md5 fb55b2c3...
```

与 443 上 `/admin` 的 md5 **完全相同** → 两入口同一 Next.js 服务，直连源站绕不过页面层。

### 5) 边界确认：真闸在后端 /api/admin

```bash
for p in manage backend console ops sys system backoffice dashboard; do
  curl -sS --noproxy '*' -o /dev/null -w "$p %{http_code} %{size_download}\n" \
       "https://<target>/api/$p/users" -H "Cookie: auth_token=<自建USER>"
done
# → 8/8 全部 404 / 45 B / {"code":10004,"message":"Resource not found"}
#   与随机前缀 /api/zzzz/users 逐字节同形态
curl -sS --noproxy '*' "https://<target>/api/user/profile" -H "Cookie: auth_token=<自建USER>"
# → 200 / 224 B / {"code":0,...,"role":"USER"}  ← 证明会话有效，不是被降权
```

⇒ 后台 API 只挂在 `/api/admin` 一个前缀，其余别名未挂载（不是"403 角色门"）；
`/api/admin/**` 才是真正的鉴权边界。

## 四、判据清单

1. `/admin` 返回 200 且**不含** `_not-found`，而错误候选路径全部 404 且含 —— 真路由；
2. 匿名与普通用户的同名页面响应 **md5 完全相同** —— 服务端零角色校验；
3. 首屏 grep 业务字段 0 命中 —— 无数据落地，只能定 info-leak，不能升级为数据访问控制；
4. chunk 里能 grep 到 `role==="ADMIN"` 一类前端判权字面量 + `/admin/*` 菜单数组 —— 授权模型泄露；
5. 源站与 443 的响应 md5 相同 —— 排除"CDN 层挡住、源站可绕"的误判；
6. `/api/admin/**` 仍 401/403，且别名前缀全 404 —— 数据不可读，别把路由泄露写成后台沦陷。

## 五、常见失败原因

- **把 404 外壳当后台**：Next.js 的 `_not-found` 页面也是 200 级观感的 HTML，必须比体积/md5/`_not-found`；
- **chunk 名写死**：`/_next/static/chunks/<hash>.js` 随每次构建变化，必须从 `/admin` 的 HTML 现取；
- **双态对比没做**：只打匿名就断言"零校验"，说服力不足；要拿普通 USER 做同 md5 对照；
- **会话失效导致误判**：先用 `/api/user/profile` 反证会话有效，再解读 403/404；
- **走 mitm 代理**：可能改写响应或注入脚本，导致 md5 对比失真；`--noproxy '*'` 直连。

## 六、边界与证伪条件

- 未取得任何后台数据：4 发取证（`/admin/orders`、`/admin/users` 各双态）全部为无数据外壳；
- 未做任何写操作；全程只读 GET；
- 若任一 `/admin/*` 响应体出现订单号 / 用户邮箱 / 密钥 / CVV，应升级为数据访问控制类；
- 若任一别名 API 前缀返回 403/42B/10003 或 200 业务数据，则"后台只挂 /api/admin"判断不成立。

## 七、修复建议

1. 页面路由层加服务端角色判定（middleware 或 SSR 内校验），非 ADMIN 直接 302/403，不要只靠客户端 `useRequireAdmin`；
2. 后台 SPA 与前台分开部署/子域，避免公开 chunk 暴露完整模块路径；
3. 前端只做体验层隐藏，**服务端必须独立鉴权**（当前 `/api/admin/**` 已做到，需保持并覆盖所有新增模块）；
4. 结合本任务其他条目（源站 3011/3012/3013 直连、XFF 限流重置）一并收敛源站暴露面。