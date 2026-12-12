# 未公开第二部署的子域发现 + /app.js 接口地图泄露（Express 前后端分离站）

## 适用面
- 目标：`staging.<root>` 这类**未公开第二部署**——CT 日志里有独立证书，但从未出现在任何导航/DNS 字典/资产台账里。
- 通用形态：Express / Next / Vite 直出站点，管理后台是 SPA（`<main id="app"></main>` + `/app.js`），前端 bundle 零凭据可读且内含全部后端路由常量。
- 关键：先用「字节差异 + 后台实现差异」证明它是**独立第二套部署**，再谈接口地图。否则只是同一部署的别名（CDN/预览域），结论会被推翻。

## 前置条件
- 无需任何凭据（零 Cookie、零 Authorization）。
- 出网可用；该族域名有 TLS 连接级中断噪声，curl 建议 `-k --http1.1 --retry 2-4 --retry-all-errors`。
- **必须 `--noproxy '*'` 直连**（走本机/企业代理会被改写或 TLS EOF，是本类目标最常见假阴性）。

## Step 0 名字来源：公开 CT 日志，不猜字典

```bash
ROOT=<root-domain>

# crt.sh（多次拉取更稳，偶发 502）
for i in 1 2 3; do
  curl -sS -k --noproxy '*' --retry 3 \
    "https://crt.sh/?q=${ROOT}&output=json" -o ct_$i.json && break
done
python3 - <<'PY'
import json,glob
names=set()
for f in glob.glob('ct_*.json'):
    try: data=json.load(open(f))
    except Exception: continue
    for r in data:
        for n in (r.get('name_value') or '').split('\n'):
            if n.strip(): names.add(n.strip().lower())
print('\n'.join(sorted(names)))
PY

# 交叉核对（可补出 crt.sh 漏掉的）
curl -sS -k --noproxy '*' \
  "https://api.certspotter.com/v1/issuances?domain=${ROOT}&include_subdomains=true"
```

判据：去重后通常只剩 `*.root / root / staging.root / www.root`。看一眼 staging 证书的 `not_before`——有独立证书 = 独立部署的强信号。

## Step 1 证明「这是独立第二部署」三项硬判据

```bash
S=https://staging.${ROOT}
P=https://${ROOT}

curl -sS -k --http1.1 --noproxy '*' --retry 3 "$S/"         -o s.html -D s.hdr -w '%{http_code} %{size_download}\n'
curl -sS -k --http1.1 --noproxy '*' --retry 3 "$P/"         -o p.html -D p.hdr -w '%{http_code} %{size_download}\n'
sha256sum s.html p.html
grep -oE '<link[^>]*canonical[^>]*>' s.html p.html
curl -sS -k --http1.1 --noproxy '*' --retry 3 "$S/admin/login" -o s_admin.html -w '%{http_code} %{size_download}\n'
curl -sS -k --http1.1 --noproxy '*' --retry 3 "$P/admin/login" -o p_admin.html -w '%{http_code} %{size_download}\n'
grep -c 'name="password"' s_admin.html p_admin.html   # 整页表单 vs SPA 空壳
```

三层判据（全部满足才算独立第二部署）：
1. 根页同 title 但 **sha256 不同**（本例 7257B vs 89358B）；
2. canonical / og:url **自指**（不是跳转壳、不是占位页）；
3. `/admin/login` 实现不同（本例 staging 4375B SPA 空壳 `<main id="app"></main>` + `/app.js`；生产 69736B 服务端整页表单）。

补充软判据：导航入口差异（staging 缺 `/codex`）、栏目数差异（staging `/user/api/index/data` 5 分类 vs 生产 7 分类）、图片资源指向站外另一域。

## Step 2 抓前端 bundle，抽接口地图（零凭据）

```bash
curl -sS -k --http1.1 --noproxy '*' --retry 4 "$S/app.js" -o app.js -w '%{http_code} %{size_download}\n'
grep -oE '"/(admin|user|app)/api/[A-Za-z0-9_./{}-]+"' app.js | sort -u
```

本例命中 15 条（123966B）：

```
/admin/api/login        /admin/api/logout      /admin/api/me
/admin/api/products     /admin/api/product-codes
/user/api/auth/login    /user/api/auth/logout  /user/api/auth/me
/user/api/auth/register /user/api/auth/activate     <- 兑换凭证激活的 JSON 形态
/user/api/order/create  /user/api/index/data
/user/api/index/appStorePrices                  /user/api/guides
/user/order/queue
```

要点：`/user/api/auth/activate` 这类**兑换凭证激活**端点通常只出现在 SPA bundle 里，生产的整页后台完全看不到——这就是「接口地图扩张」的实际价值。

## Step 3 逐条只读 GET，做三态鉴权判据

```bash
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
for p in /admin/api/me /admin/api/products /admin/api/product-codes \
         /user/api/index/data /user/api/index/appStorePrices; do
  printf '%-40s ' "$p"
  curl -sS -k --http1.1 --noproxy '*' --retry 4 -A "$UA" -H 'Accept: application/json' \
       -o "b$(echo $p|tr '/' '_').json" -w '%{http_code} %{size_download}\n' "$S$p"
  sleep 1
done
```

| 观测 | 解释 |
|---|---|
| `200 / 40B {"code":200,"msg":"success","data":null}` | **先放行执行、再在 handler 内判空**（不是路由级拦截）；说明该中间件对所有 /admin/api/* 都放行 |
| `401 / 60B {"code":401,"msg":"请先登录管理员后台"}` | 有独立鉴权层，接口可达但数据面未越权 |
| `200 / 113041B` 大 JSON | 零鉴权数据面（本例 appStorePrices 全量分区价格 + updatedAt） |

生产侧对照可反证「两套实现」：生产 `/admin/api/login` → `404 {"code":404,"msg":"接口不存在"}`，而 staging 有该路由。

## 判据汇总（四条缺一不可）
1. CT 日志给出的名字 + staging 有独立证书；
2. 根页与生产 sha256 不同且 canonical 自指；
3. `/admin/login` 实现与生产不同（SPA 空壳 vs 整页表单）；
4. `/app.js` 零凭据可读且含 `/admin/api/*` 与 `/user/api/*` 路由常量。

## 常见失败原因

| 现象 | 原因 / 处理 |
|---|---|
| 502 / TLS EOF / 空回 | 该族域名有连接级中断噪声 → `--http1.1 --retry 2-4 --retry-all-errors`，串行 ≥1.5s |
| 200 但是 CDN/代理页 | 没直连 → 加 `--noproxy '*'`；比对 content-length 与 sha256 |
| 根页与生产字节相同 | 只是别名（预览/CDN 域），不是独立部署，结论作废 |
| /app.js 404 | 后台不是这套 SPA 构建；从 `/admin/login` 的 HTML 里重新找 `<script src>` |
| 全部 401 | 鉴权是真的；本条价值只在「资产发现 + 接口地图」，不要往越权上硬凑 |
| 只有 `data:null` | 那是「先放行再判空」，不是无鉴权；需再拿合法会话验证业务面 |

## 影响边界（如实）
- 已实证：独立第二部署存在；`/app.js` 零凭据泄露 15 条真实路由；`/admin/api/me` 无会话 200-null（中间件放行结构）；`/admin/api/products`、`/product-codes` 401 有效；`/user/api/index/appStorePrices` 零鉴权 113KB。
- 未实证：**未取得任何管理员会话、未提交口令、未读取任何订单/兑换凭证/用户记录**。定 low。
- 复用价值：把同一目标族的测试面从「前台 + 整页后台」扩到「从未被测过的 JSON API 层」，并把兑换凭证激活端点（`/user/api/auth/activate`）首次纳入视野。