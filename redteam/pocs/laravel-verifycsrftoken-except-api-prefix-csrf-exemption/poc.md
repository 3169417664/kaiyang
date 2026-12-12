# Laravel VerifyCsrfToken::$except 同时豁免 `callback/*` 与 `api/*`

## 0. 一句话
BeikeShop（Laravel 系）`app/Http/Middleware/VerifyCsrfToken.php` 的 `$except = ['callback/*','api/*']`；而 `app/Http/Kernel.php` 的 **api 中间件组本身就不含 VerifyCsrfToken**。`api/*` 这条豁免属于重复放大：任何被挂到 web 组、路径又落在 `/api/` 下的状态改写路由都会跳过 CSRF token 校验。

## 1. 代码位置与事实
```php
// app/Http/Middleware/VerifyCsrfToken.php
protected $except = ['callback/*', 'api/*'];
```
```php
// app/Http/Kernel.php
// :41 / :53 / :68  shop / admin / web 三组均挂载 VerifyCsrfToken
// :72-79  api 组 = throttle:api, SetAppTimezone, SetLocaleShopApi, SetCurrencyShopApi, SubstituteBindings
//          —— 不含 VerifyCsrfToken
```

## 2. 框架行为（vendor/laravel/framework 12.30.1）
`VerifyCsrfToken::handle()` 的短路顺序：
```
isReading($request) || runningUnitTests() || inExceptArray($request) || tokensMatch($request)
```
- `inExceptArray()` 用 `Str::is()` 做通配匹配 → `api/*` 命中 `/api/` 下**所有**路径；
- 四项全假则抛 `TokenMismatchException`（419）。

## 3. 判定标准
- **成立条件**：`grep` 到 `$except` 含 `api/*`（代码事实）。
- **利用面取决于路由归属**：
  - 若所有 `/api/*` 都只走 api 组（无 CSRF），本条只是「防御纵深缺失」，不新增可利用面；
  - 若存在状态改写路由挂在 web 组且路径以 `/api/` 开头，则这些路由可被跨站直接触发（还需过 Cookie SameSite 等浏览器侧条件）。
- 本实例 `/api/*` 路由由**闭源** `beike/ShopAPI/Routes/api.php` 动态加载（本地工作副本无该目录）→ 线上可利用性**未验证**，不得直接报「可 CSRF」。

## 4. 修复
- `$except` 收敛为 `['callback/*']`；
- `/api/*` 交给 api 组的无状态设计，不要「web 组 + 整前缀豁免」混搭；
- 确需在 web 组暴露 `/api/` 路由时，逐条列白名单，禁止整前缀豁免。

## 5. 常见失败原因 / 误判
1. 只看到「api 组无 CSRF」就判「无影响」：还要查 `/api/` 路径是否可能落到 web 组（路由文件、路由缓存、插件路由）。
2. 只看 `$except` 就判「可 CSRF」：必须找到真实的状态改写路由，并确认认证态可被跨站携带（SameSite=Lax/Strict 会直接封死）。
3. 把 `callback/*` 一起判为问题：支付回调通常确需豁免，本条问题只在 `api/*` 这条**冗余**豁免。

## 6. 关联
- 同站群 Laravel 路由漏挂鉴权：kb#1283（b2b 购物车/结算写入口）、kb#27511（store ShopAPI /api/rmas）、kb#28242（config/app.php APP_DEBUG 无安全默认值）。
- 检索词：Laravel、VerifyCsrfToken、$except、CSRF、inExceptArray、TokenMismatchException、BeikeShop、中间件组。