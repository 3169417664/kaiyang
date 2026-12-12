# platform 系博彩平台匿名目录接口回吐未替换的后台 DB 列名 / 翻译 key 占位符

## 一句话

匿名可达的公开 casino/内容目录接口，把 i18n 翻译层**未替换的后台占位符**原样下发：`db column_._backoffice_._<列名>`、`casino games label_._platform_`、`game recommendations_._platform_`、`default_._platform_`。同时同条返回 `dev_id` / `is_live` / `hidden` / `game_count` 等内部运营配置字段，等于把后台 DB 列命名口径与翻译 key 结构（命名空间 → 模块 → key）送给攻击者，可直接当后台字段地图 / 管理面枚举字典使用。

## 前置条件

- 目标为 platform 系自研博彩平台（`/api/v2/casino/*`、`/api/v3/casino/*` 路由族，响应为标准 JSON，`data[]` 数组）。
- **零凭据**：无需账号、Cookie、Authorization。
- 必须直连：`curl -sk --noproxy '*'` 或 python `http.client`（`trust_env=False`）。走本机/平台 mitm 代理会改写响应，是本类目标最常见的假阴性来源。
- 普通浏览器 UA + `Accept: application/json` 即可，无需特殊设备头。

## 复现步骤

设 `T=https://platform.<brand>.com`。

### 0) 阴性基线（必做）

```bash
curl -sk --noproxy '*' "$T/api/v2/__nope_<随机数>__?cb=random" \
  -o /dev/null -w '%{http_code} %{size_download}\n'
# → 200 / ~66B / md5 固定（未路由兜底信封）
```

同刻打一个已知正常接口（如 `/api/v2/configurations`）应 200；两者包络必须不同，才能证明后续命中的是源站真实业务分支，而不是统一拦截层或 SPA 兜底。

### 1) 主判据：后台 DB 列名占位符

```bash
curl -sk --noproxy '*' -H 'Accept: application/json' \
  "$T/api/v2/casino/category" -o cat.json -w '%{http_code} %{size_download}\n'
# → 200 / 6561B / md5 e378833afb
# data[0] = {"id":30,"name":"db column_._backoffice_._popular","slug":"popular",
#            "dev_id":"popular","is_live":false,"hidden":false,"game_count":147,...}
# data[1].name = "db column_._backoffice_._lobby"
# data[2].name = "db column_._backoffice_._new"
```

判据：`name` 字段出现字面量 `db column_._backoffice_._`，且同条带 `dev_id`（与后缀同值）、`is_live`、`hidden`、`game_count` 等后台运营字段。

### 2) 翻译 key 三命名空间占位符（跨接口复现，排除单点偶发）

```bash
for p in /api/v3/casino/game \
         /api/v2/casino/game-recommendations \
         /api/v2/casino/games-collections \
         /api/v2/registration-document-types/list; do
  curl -sk --noproxy '*' "$T$p" -o out.bin -w "$p %{http_code} %{size_download}\n"
  grep -oE '(casino games label_\._platform_|game recommendations_\._platform_|default_\._platform_)' out.bin | sort | uniq -c
done
```

实测回执：
| 接口 | 状态/体积/md5 | 命中 |
|---|---|---|
| `GET /api/v3/casino/game` | 200 / 80855B / f17cbc7c4a | `casino games label_._platform_` |
| `GET /api/v2/casino/game-recommendations` | 200 / 162136B / b862fa24d7 | `casino games label_._platform_` + `game recommendations_._platform_` |
| `GET /api/v2/casino/games-collections` | 200 / 623381B / ef9492c80e | `default_._platform_` |
| `GET /api/v2/registration-document-types/list` | 200 / 485B / 8d5cb374fa | `default_._platform_` |

判据：**至少两个不同接口**命中同一命名空间占位符即成立（非单接口偶发）；三类前缀 `db column` / `label` / `default` 同时出现时，说明翻译层覆盖了后台列名、模块标签和默认命名空间三条链路。

### 3) 负向对照

```bash
curl -sk --noproxy '*' "$T/api/v2/__nope_<随机>__?cb=random"   # 200 / 66B 未路由兜底
curl -sk --noproxy '*' "$T/api/v2/configurations"               # 200 正常业务
```

两者与上述业务包络互异 ⇒ 差异来自源站真实业务分支。

## 判据速查

- 命中字符串：`db column_._backoffice_._`、`label_._platform_`、`default_._platform_`
- 命中位置：`data[].name`（分类/合集/推荐位）、`data[].label` 或等价展示字段
- 同条伴随字段：`dev_id`（内部开发/运营标识）、`is_live`、`hidden`、`game_count`
- 失败判据：未路由兜底 66B 固定信封 / 鉴权门 274B —— 出现即为路由/鉴权问题，不是漏洞不成立

## 失败时的常见原因

1. 走了本机/平台 mitm 代理，响应被改写或 TLS 被掐断（第一假阴性来源）；必须 `--noproxy '*'`。
2. 用了 HEAD 或缺少 `Accept: application/json`，部分路由回 405/406。
3. 大响应（`games-collections` 600KB+）未加 `-m 30`，被默认超时截断导致 grep 未命中。
4. 打到了 CDN 缓存的旧构建或 SPA 兜底页；确认响应 `Content-Type: application/json` 且 `data` 为数组。
5. 不同部署/语言参数下占位符可能被正常翻译替换；先用默认语言与无 Cookie 起点复现，再换 `Accept-Language` 对照。

## 影响与定级（low）

- 泄露的是**占位符字符串 + 公开运营配置**，不含凭据、源码正文、PII、资金数据。
- 价值在于：暴露后台 DB 列命名口径（`backoffice_._<column>`）与翻译 key 结构（命名空间 → 模块 → key），可作为后台字段地图、接口/管理面枚举字典、参数名爆破候选集。
- 对 `name` / `label` / `key` 直接投 `column_._` 值**无响应分叉**，未取得任意列读取能力，不能升级为 SQL/越权读取。
- 定级 low：信息价值真实但无直接资金/权限影响。

## 相关条目

- kb#1046 / kb#967：platform 系 casino/tops 与 tournaments 匿名读接口泄露他人 userId/投注额（同族匿名读面）
- kb#508：platform 系 v1 收银台 `Pgw-Authorization` 形状绕过（同族平台收银面）
- kb#540：platform `/api/v2/data-export` 认证态自导出 PII（同族数据面）