# Laravel 商城 APP_DEBUG 无安全默认值 + .env.example 默认 true + debugbar 已装：部署即生产调试信息外泄（本地源码审计）

## 0. 适用与前置
- 目标：Laravel 系应用源码（本例 BeikeShop 结构：`config/app.php` + `beike/Helpers.php` + `vendor/`）。
- 本条目是**纯离线代码审计**，零网络请求；不需要目标可达，也不产生流量。
- 工具：`grep`/`rg`、`sha256sum`、`composer`/`php`（如需跑断言）。

## 1. 四步定位（每条都要留证据）
```bash
# ① 默认值：config/app.php 里 debug 是否有第二参数（安全默认值）
grep -nE "'debug'\s*=>" config/app.php
# 命中 `'debug' => env('APP_DEBUG'),` → 无默认值（env 缺失时为 null，安全性完全依赖 .env）

# ② 示例配置：部署时最常见的复制源
grep -nE '^APP_DEBUG=' .env.example .env 2>/dev/null
# 命中 `.env.example:4: APP_DEBUG=true` → 按 README 的 `cp .env.example .env` 部署即开启 debug

# ③ 是否已装调试组件（决定 debug=true 的实际危害面）
grep -nE 'laravel-debugbar|barryvdh' composer.json composer.lock 2>/dev/null
python3 - <<'PY'
import json
d = json.load(open('vendor/composer/installed.json'))
pkgs = d.get('packages', d if isinstance(d, list) else [])
for p in pkgs:
    if 'debugbar' in p['name']:
        print(p['name'], p['version'])
PY
# 本例命中 barryvdh/laravel-debugbar v3.16.0

# ④ 代码里是否在 debug 开启时主动写 debugbar
grep -rnE 'Debugbar::log|has_debugbar\(\)|config\(.app\.debug.\)' app/ beike/ 2>/dev/null
# 本例 beike/Helpers.php:716-723：hook_filter() 在 config('app.debug') && has_debugbar() 时调用 Debugbar::log()
```

## 2. 判据（三条同时成立才落「可外泄」）
1. `config/app.php` 的 debug 项**没有**安全默认值（`env('APP_DEBUG')`，无第二参数）；
2. `.env.example`（或安装脚本/容器 env 模板）里 `APP_DEBUG=true`；
3. vendor 里存在 debugbar/Ignition 等调试组件，且代码路径在 debug 开启时会写入/渲染调试数据。
→ 部署方按示例复制 env 时，生产即为 `APP_DEBUG=true`；异常页/`_debugbar` 接口会把 webroot、源码行号、SQL、环境变量、内部类名暴露给未认证访问者。

## 3. 修复与验证
```php
// config/app.php
'debug' => env('APP_DEBUG', false),   // 必须给安全默认值
```
```diff
# .env.example
- APP_DEBUG=true
+ APP_DEBUG=false
```
验证（两条都要跑）：
```bash
php artisan config:clear && php artisan config:cache   # 清掉缓存里的旧值
php artisan tinker --execute="var_dump(config('app.debug'));"   # 期望 bool(false)
```
- 单元测试断言：清空 `APP_DEBUG` 环境变量后 `config('app.debug') === false`；`.env.example` 中不得出现 `APP_DEBUG=true`。
- 若使用容器/编排：检查 `docker-compose.yml`/`Dockerfile`/Helm values 是否也硬编码了 `APP_DEBUG=true`。

## 4. 常见失败原因
| 现象 | 原因 | 处置 |
|---|---|---|
| 认为「env 缺失时 null 也是 false，安全」 | 忽略了部署流程会复制 `.env.example` | 必须同时检查示例/模板文件；`null` 不等于「有安全默认值」 |
| 改了 config 但线上仍旧 debug | `bootstrap/cache/config.php` 配置缓存未刷新 | `php artisan config:clear` 后重新 cache |
| 只看到 `.env` 是 false 就结案 | `.env` 不入库、每个部署实例独立生成 | 以 `.env.example`/部署模板为准；`.env` 只作旁证 |
| 认为装了 debugbar 无害 | debugbar 会在 debug 开启时注入 `_debugbar/*` 路由与响应头 | 生产必须 `APP_DEBUG=false` 或移除 debugbar |
| 补丁「以为写了」 | 工作副本与 base/patched 完全同 sha256 | 落补丁前后各算一次 sha256，并 diff 出实际变更 |

## 5. 本实例证据边界
- 仅代码审计，未在公网实例上触发调试页；因此严重度按「配置缺陷」定为 medium。
- 复核基线：`config/app.php` sha256 `eae90c421d18eb3d238c8367c681606121f102ef0244655df449f9dd943f31a`，303 行；与 base/patched 两份对照逐字节一致 → 补丁尚未写入。