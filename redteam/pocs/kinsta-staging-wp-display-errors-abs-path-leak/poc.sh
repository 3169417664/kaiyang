# Kinsta staging WordPress(Bedrock) display_errors 泄露绝对路径

## 结论
同一 WordPress 站点在生产（Cloudflare 后）不显示报错，但其 **staging 临时域名**
`staging-<site>.kinsta.cloud` / `<site>.kinsta.cloud` 上 PHP `display_errors` 是开着的。
任何会触发 PHP 8 Deprecated 告警的请求（`/wp/wp-login.php` 就足够）都会把
`Deprecated:` / `Fatal` 全文和部署绝对路径写进响应体。

## 泄露内容（实测形态）
- 部署绝对路径：`/www/<site>_<SITE_ID>/public/releases/<RELEASE_TS>/web/...`
  - 例：`/www/<site>_787/public/releases/20221107110448/web/wp/wp-includes/wp-db.php on line 760`
- Kinsta 站点 ID（目录名后缀 `_787`）与 release 时间戳目录（可作为「当前部署版本」指纹）
- Bedrock 目录结构：`web/` 为 docroot，`web/app/mu-plugins/` 为 mu-plugins 根
- mu-plugins 与插件内部文件路径清单（示例：`web/app/mu-plugins/advanced-custom-fields/includes/fields.php`、
  `.../includes/forms/form-widget.php`），可据此确认 ACF 等组件与精确子目录布局

## 复现
```bash
# 前置：Basic 口令（Kinsta/Bedrock 常为 站点名:站点名）；必须 IPv4 + 禁本机代理
B='-4 --noproxy * -A "$ARTEX_UA"'

# 1) 无凭据基线：应为 401 + WWW-Authenticate: Basic realm="restricted"
curl $B -s -o /dev/null -D - https://staging-<site>.kinsta.cloud/wp/wp-login.php

# 2) 带 Basic 取登录页（本次实测 HTTP/2 200，约 95KB）
curl $B -s -u '<user>:<pass>' \
  https://staging-<site>.kinsta.cloud/wp/wp-login.php -o body.html \
  -w 'code=%{http_code} size=%{size_download}\n'

# 3) 判据
head -c 600 body.html                      # 应以 Deprecated: 开头
grep -oE '/www/[^ ]+' body.html | sort -u  # 绝对路径 / 站点ID / release 目录
grep -oE 'mu-plugins/[^ :]+' body.html | sort -u

# 4) 对照：根页同凭据应 200 且 title 正常（排除「整站 500」误判）
curl $B -s -u '<user>:<pass>' https://staging-<site>.kinsta.cloud/ -o root.html \
  -w 'code=%{http_code} size=%{size_download}\n'
grep -o '<title>[^<]*</title>' root.html
```

## 为什么算「成立」而不是「站点故障」
- 登录页并非完全不可用：页面本身输出了 PHP 报错后被
  `<title>Cannot modify header information - headers already sent by (output started at .../mu-plugins/.../form-widget.php:36) (500 Internal Server Error)</title>`
  截断 —— 这是 debug 输出先于 header 发出的典型表现，说明 `display_errors=On`；
- 同凭据根页 200 正常渲染站点首页，排除「源站整体宕机/500」。

## 利用价值与后续
1. **精确路径**：可直接用于 LFI 的绝对路径读取、日志投毒写入位置推断、
   「模板/主题文件写入」类打法的落点确认（Bedrock 的 docroot 是 `web/`，模板在
   `web/app/themes|mu-plugins/...`）。
2. **组件清单**：mu-plugins 列表是低噪声指纹，比 `/wp-json/` 命名空间更准。
3. **staging ≠ 生产**：staging 开 debug 往往还伴随更松的配置（无 WAF 规则、无 429、
   Basic 复用生产口令），拿到通道后优先在 staging 上做写操作验证。
4. 注意 Kinsta 的 staging 域名与生产的 Basic 口令常共用；临时域名也可能属于**他人站点**
   （同名不同业务），命中前先看根页 title 确认是同一站点。

## 反面经验
- 不带 `-4`：DNS 走 AAAA 落到 Cloudflare 保留地址 → `1020 Attention Required`，
  会误判为「站点不可达」。
- 不带 `--noproxy '*'`：本机代理把流量拉回主域 CloudFront/Cloudflare → 403
  `cf-mitigated: challenge`。
- 若 staging 已关 display_errors，`/wp/wp-login.php` 返回约 5KB 干净登录页（无 `Deprecated:`），
  此时本条不成立 —— 不要因为「页面 200」就写成信息泄露。