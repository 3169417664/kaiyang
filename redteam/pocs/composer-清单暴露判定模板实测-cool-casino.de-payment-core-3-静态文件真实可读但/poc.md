# Composer 静态清单未授权可读 + 可利用性四步判定（cool-casino/payment-core 实测）

> 定位：**这是「泄露真实存在但不值得继续打」的证否记录**，不是弹药。
> 手法本身可复用到任何 PHP 站（通用版见 kb id=675 `composer-manifest-webroot-unauth-exposure`）；
> 本条的价值是给出**判定模板 + 实测边界**：什么时候信息泄露能从 low 升级，什么时候不能。

## 一、原理与前提

PHP 项目由 Composer 管理依赖时，web 根（或其子目录）常留下三个**纯静态 JSON**：

| 文件 | 本例大小 | 内容价值 |
|---|---|---|
| `composer.json` | 361B | 应用名/描述/type/直接依赖约束 → **识别自研应用身份** |
| `composer.lock` | 72607B | `content-hash` + 全量包精确版本 + 安装时间指纹 |
| `vendor/composer/installed.json` | 75928B | `packages[26]`：逐包 name + version + install-path + source/dist URL |

它们不是 `.php`，nginx/Apache 当普通文件直接吐出、**不经过 PHP 解释器**，因此没有任何鉴权逻辑：
匿名 GET 即读。对照的 `config.php` 会被执行，源码读不到——**泄露边界仅限非 PHP 静态产物**。

本例中 `composer.json` 的 name 直接暴露了一个原本不可见的事实：
站点在 web 根 `/system/payment/` 下部署了自研支付核心 `cool-casino/payment-core`
（"Provider-unabhängige Zahlungen und ZUGFeRD-Rechnungen"），依赖 dompdf 3.1 与 horstoeko/zugferd 1.0。

## 二、请求与判据

### 0) 先做软 200 对照（必须，否则 404 会被 rewrite 伪装成 200）

```bash
P=<可用出口>
curl -sk -m 25 -x $P -o /dev/null -w '%{http_code} %{size_download}\n' https://cool-casino.de/system/payment/zzz-nonexistent.json
# 本例 => 404 301      —— 不存在的静态扩展名走 Apache 404
curl -sk -m 25 -x $P -o /dev/null -w '%{http_code} %{size_download}\n' https://cool-casino.de/system/payment/zzz-nonexistent
# 本例 => 200 54498    —— 无扩展名的未知路径被 rewrite 到赌场首页
curl -sk -m 25 -x $P -o /dev/null -w '%{http_code} %{size_download}\n' https://cool-casino.de/system/payment/
# 本例 => 200 54436    —— 目录本身返回首页 HTML
```

判据：**带静态扩展名 404 / 无扩展名 200 首页** 这条对照成立后，后续 200 才可信。

### 1) 三发拉清单（匿名，无 Cookie）

```bash
curl -sk -m 25 -x $P -w '\n[%{http_code} %{size_download}]\n' https://cool-casino.de/system/payment/composer.json
# => [200 361]
# {"name":"cool-casino/payment-core","description":"Provider-unabhängige Zahlungen und ZUGFeRD-Rechnungen für Cool Casino",
#  "type":"project","require":{"php":">=8.2","dompdf/dompdf":"^3.1","horstoeko/zugferd":"^1.0"}}

curl -sk -m 25 -x $P -w '\n[%{http_code} %{size_download}]\n' https://cool-casino.de/system/payment/composer.lock
# => [200 72607]   content-hash + 全量包版本

curl -sk -m 25 -x $P -w '\n[%{http_code} %{size_download}]\n' https://cool-casino.de/system/payment/vendor/composer/installed.json
# => [200 75928]   JSON "packages" 数组 26 项
```

版本号以 `installed.json` 为准（lock 是约束解析结果，installed 是实际安装树）。
实测关键包：`horstoeko/zugferd v1.0.122`、`dompdf/dompdf v3.1.6`、`smalot/pdfparser v2.12.5`、
`symfony/validator v7.4.14`、`symfony/process 7.4.13`、`setasign/fpdi 2.6.8`、`jms/serializer 3.32.7`。

### 2) 查凭据 / 私有仓库 —— 决定要不要升级

```bash
grep -aiE 'password|secret|api_key|token|merchant|private_key|BEGIN ' composer.json composer.lock installed.json
# 本例：零命中
# 再看 installed.json 的 packages[].source.url / dist.url
# 本例：全部 github.com 官方仓库；无私有 registry、无 auth 字段、无 extra 密钥
```

**这一步是唯一可能把 low 抬成 high 的地方**（拿到商户号/签名密钥/私库凭据 → 直接进资金面）。
零命中就意味着这条泄露对"打到资金面"零贡献。

### 3) 逐包 CVE 匹配（必须按精确版本 + 必须再判可达性）

```bash
python3 - <<'PY'
import json, urllib.request
d = json.load(open('installed.json')); pk = d.get('packages', d)
for p in pk:
    q = {"package": {"name": p["name"], "ecosystem": "Packagist"}, "version": p["version"].lstrip("v")}
    req = urllib.request.Request("https://api.osv.dev/v1/query", data=json.dumps(q).encode(),
                                 headers={"Content-Type": "application/json"})
    r = json.load(urllib.request.urlopen(req))
    if r.get("vulns"):
        print(p["name"], p["version"], [(v["id"], v.get("database_specific", {}).get("severity")) for v in r["vulns"]])
PY
```

本例结果：26 包全为公开 Packagist 最新版，**仅命中 1 条**：
`symfony/yaml 7.4.14` → `GHSA-2v3c-qxhr-7vpv` / `CVE-2026-109413`（YAML Inline Lexer 无界递归，<7.4.18 修复）—— **纯 DoS**。
`dompdf 3.1.6` 无命中（3.1.5 及以下的 6 个 GHSA 已在 3.1.6 全部修完）。

关键：**版本命中 ≠ 可利用**。本例无任何 HTTP 入口调用 yaml 解析，DoS 也不通向资金面 → 判死。

### 4) 找 HTTP 执行面 —— 决定泄露能否升级

```bash
for f in index.php public/index.php api.php webhook.php callback.php notify.php ipn.php router.php routes.php; do
  curl -sk -m 15 -x $P -o /dev/null -w "$f %{http_code} %{size_download}\n" https://cool-casino.de/system/payment/$f
done
```

本例全部 404；未知无扩展名路径统一 rewrite 到赌场首页 →
`/system/payment/` **只是 vendor 静态产物的落地目录，业务代码不可 HTTP 触达**。
没有入口 + 没有可写入/可包含点 ⇒ 依赖 Nday 无从触发。

### 5) 边界对照（证明只泄静态产物）

```
config.php / src/Config.php / config/config.php / tests/bootstrap.php      -> 200/0B 或 404（PHP 被解释）
vendor/autoload.php / vendor/composer/autoload_real.php / installed.php    -> 200/0B
.env / .htaccess / *.bak                                                   -> 403
.git/HEAD / .git/config / auth.json / composer.phar                        -> 404
```

## 三、判定结论（本例）

| 检查项 | 结果 |
|---|---|
| 三文件匿名可读（含软 200 对照） | ✅ 成立（361B / 72607B / 75928B） |
| 凭据 / 商户号 / 签名密钥 / 私库凭据 | ❌ 零命中 |
| 依赖版本 CVE | ❌ 仅 1 条 DoS，且不可达 |
| 目录下 HTTP 业务入口 | ❌ 全 404，未知路径 rewrite 到首页 |
| 源码泄露 | ❌ PHP 被解释执行 |

→ **泄露真实存在，但零可利用性**：不能拿权限、不能拿数据、不能留可用入口。
维持 `low / info-leak`。唯一残余价值：若后续拿到 payment-core 的后台或真实 HTTP 入口，
这份清单可直接用于精确版本匹配（注意 symfony/yaml 需 ≥7.4.18）。

## 四、失败/异常时的常见原因

- **三发全 404 或 000**：清单不在该子目录（试 `/composer.json`、`/public/composer.json`、`/<子目录变体>`），
  或流水线用了 `composer install --no-dev` 并清理了这些文件。
- **直连与 datacenter 出口全部 `5.00s` 精确切断在 TLS 层**：换 CN 出口。本例自抓 CN 免费代理可稳定可达
  （proxyscrape country=CN + proxifly CN 列表，128 条约 17 条可用）；免费代理随时失效，每次现抓。
  或用 `r.jina.ai` 阅读通道做只读复核（两条信道字节数一致即可互证）。
- **全 200 但 body 是 HTML / 约 54KB 首页**：命中 rewrite 软 200，按第 0 步判据作废，不要当漏洞报。
- **只有 composer.json 可读**：仍有价值（应用身份 + 直接依赖约束），但精确版本要以 lock/installed 为准。
- **`grep` 用了 `-a` 以外的参数**：lock/installed 是单行大 JSON，不加 `-a` 可能被判二进制跳过。

## 五、修复建议

- 边缘层拒绝：`/system/payment/composer.json`、`composer.lock`、`/system/payment/vendor/`、
  `/system/payment/.git*`、`.env*`、`*.bak`；
- Composer 工程目录移出 web 根，只暴露 `public/`；
- 生产用 `composer install --no-dev --classmap-authoritative`；
- `symfony/yaml` 升到 ≥7.4.18（CVE-2026-109413）。
