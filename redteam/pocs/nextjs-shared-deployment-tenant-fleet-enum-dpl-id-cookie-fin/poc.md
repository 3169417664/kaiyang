# Next.js 多租户套壳站群测绘（同 deployment + 固定会话 Cookie 名）

## 0. 适用前提

- 目标形如「一套代码 → 多个品牌/商户域名」（套壳 SaaS：代充站、兑换站、发卡站最常见）。
- 技术栈 Next.js（Vercel 部署或自建 Node + CDN）；首页 HTML 里带
  `data-dpl-id="dpl_<时间戳>_<hash>"`，或响应头带 `x-vercel-id` / `x-matched-path`。
- 站点有后台登录面（`/login`、`/admin`），会下发**固定命名**的会话 Cookie。
- 具备 FOFA（或 Quake/Hunter 的 header 语法）凭据；能直连出网。
- 授权边界：只做只读指纹抓取与公开资产库查询；**对兄弟租户站发起业务请求前必须先确认授权范围**。

## 1. 判据总览

| 指纹 | 位置 | 含义 |
|---|---|---|
| `data-dpl-id` | 首页 HTML / 响应体 | Vercel 的一次部署（构建产物）ID，同 ID = 同一次构建 |
| `x-vercel-id` / `x-matched-path` | 响应头 | 同上（CDN/边缘回源路径信息） |
| 会话 Cookie 名 | `Set-Cookie` | 自定义前缀 + 固定后缀（如 `<brand>_admin_session`），代码常量，跨租户复用 |
| `/_next/static/chunks/<名>.js` | HTML 引用 | 含随机短哈希的 chunk 名是最强的构建指纹 |
| CT `dns_names` | 证书透明日志 | 历史/内网子域，命名常泄露业务语义（cdk / control / channel / staging） |

关系：**dpl-id 相同 ⇒ 同一套代码**；**chunk 名相同 ⇒ 同一构建**；**Cookie 名相同 ⇒ 同一代码常量**。
三者互相独立，任一命中即可扩面，两个以上命中即可下「同系统」结论。

## 2. 步骤

### ① 取部署指纹（dpl-id）

```bash
H='https://<HOST>'
curl -sS -k --noproxy '*' -D hdr.txt "$H/" -o home.html
grep -oE 'dpl_[0-9A-Za-z_]+' home.html hdr.txt | sort -u
grep -iE '^(x-vercel-id|x-matched-path|x-nextjs)' hdr.txt
```

判据：出现 `dpl_...`。对多个候选域重复执行，**ID 相同即同一次构建**。

> 自托管 Next.js 可能完全没有 dpl-id —— 直接跳到 ③ 用 chunk 名，或看 `_next/static/<buildId>/` 路径里的 buildId。

### ② 取会话 Cookie 名（跨站唯一指纹）

```bash
curl -sS -k --noproxy '*' -D - -o /dev/null "$H/login" | grep -i '^set-cookie'
```

判据：`Set-Cookie: <前缀>_admin_session=...`、`<前缀>_captcha_<purpose>_<sig>=...` 这类
「自定义前缀 + 固定后缀」的名字。它是写死在代码里的常量，**换租户域不会变**，因此可直接当检索键。
（验证码 Cookie、CSRF Cookie 同样带同一前缀，都是有效指纹。）

### ③ FOFA 反查整支站群

```bash
Q='header="<COOKIE_NAME>"'          # 或 body="<CHUNK_FILE_NAME>"
B64=$(printf '%s' "$Q" | base64 -w0)
curl -sS "https://fofa.info/api/v1/search/all?email=$FOFA_EMAIL&key=$FOFA_KEY&qbase64=$B64&size=100&fields=host,ip,port,title,domain,server" \
  | python3 -c 'import sys,json; d=json.load(sys.stdin); print("total=",d.get("total"));
[print(" | ".join(map(str,r))) for r in d.get("results",[])]'
```

要点：

- `header=` 匹配的是**完整响应头**（含 `Set-Cookie`）；`body=` 匹配响应体。
  想要「同系统」→ 用 `header="<会话 Cookie 名>"`；想要「同构建」→ 用 `body="<chunk 文件名>"`。
- `size` 先小后大（100 → 500），避免一次拉爆配额。
- 结果里 `title` 各不相同但 `server`/CDN 一致，是「同一套 SaaS 不同租户」的典型形态（各租户自定品牌名）。
- 无 FOFA 时等价替代：Quake `header:"..."`、Hunter `header="..."`；或 `cert="<主域>"` 先圈运营商资产。

### ④ 同构建独立交叉验证（必做）

```bash
curl -sS -k --noproxy '*' "$H/" -o home.html
grep -oE '/_next/static/chunks/[A-Za-z0-9._~-]+\.js' home.html | sort -u
# 挑一个「非通用名」的 chunk（含随机短段，如 1lqp_oct2o-do.js），再做：
Q='body="<CHUNK_FILE_NAME>"'
```

判据：`body=` 命中的 host 集合应与 `header=` 集合高度重合。
若只重合一部分，说明存在多个构建版本（同一产品的不同代），**不要把它们当成同一套代码**。

### ⑤ CT 日志捞内部子域（规划面）

```bash
D='<PARENT_DOMAIN>'
# certspotter（无需 key）
curl -sS "https://api.certspotter.com/v1/issuances?domain=$D&include_subdomains=true&expand=dns_names" \
 | python3 -c 'import sys,json; [print(n) for e in json.load(sys.stdin) for n in e.get("dns_names",[])]' | sort -u

# 备选 crt.sh
curl -sS "https://crt.sh/?q=%25.$D&output=json" | python3 -c 'import sys,json;
[print(n) for e in json.load(sys.stdin) for n in e["name_value"].split("\n")]' | sort -u

# 逐个子域确认是否解析（双解析器 + 通配符对照）
dig +short A <candidate> @8.8.8.8; dig +short A <candidate> @1.1.1.1
dig +short A zz-wildcard-$(date +%s).$D @8.8.8.8   # 通配符对照，避免把泛解析当资产
```

判据：出现 `cdk-<hex>control channelf.<domain>`、`*-internal`、`*-control`、`*-staging` 这类
非对外命名，且 A 记录为空 ⇒ 历史/内网规划残留。
**命名本身就是情报**（`cdk` = 兑换码、`channelf` = 通道、`control` = 管控面），可用来推测未上线的资金/兑换链路模块。
注意：不解析 ≠ 不存在，还要看证书 SAN、DNS 历史（SecurityTrails/PassiveDNS）多源确认。

### ⑥ 租户域路由差异探针（横向维度）

```bash
for h in <HOST_A> <HOST_B> <HOST_C>; do
  for p in /api/health /admin /admin/agents /api/admin/orders; do
    curl -sS -k --noproxy '*' -o /dev/null \
      -w "$h $p -> %{http_code} %{size_download}B %{content_type}\n" "https://$h$p"
  done
done
```

判据（**看体长和 content-type，不要只看状态码**）：

| 现象 | 含义 |
|---|---|
| 404 + 大体长（数万字节）+ `text/html` | 应用层渲染的 Next 404 —— `/admin` 段**已挂载**，只是路径不存在/未授权 |
| 404 + 极小体长（个位数/几十字节）+ `text/plain` | 边缘/前置层直接短路 —— 该租户域**根本没挂** `/admin` |
| 200 + 2B `OK` | 健康检查真 handler |
| 307 自跳首页 | 该域的路由策略把此路径重定向掉了 |

结论：**同一份代码，不同租户域的路由挂载表不同**（多租户按 Host 决定路由模块）。
因此「在 A 域打不通的 /admin、/api/admin/*，换 B 域重放」是一个零成本横向维度；
反过来说，A 域的阴性结果**不能**用来否定 B 域。

## 3. 常见失败原因

1. **走了代理**：该族域名对平台/企业代理常 TLS EOF 或被改写 → 全阴性。必须 `curl --noproxy '*'`（python 用 `trust_env=False` / `ProxyHandler({})`）。
2. **只用 body 不用 header**：dpl-id 在 HTML 里，若首页是纯 CSR 或边缘缓存改写，会抓不到；改查响应头与静态 chunk。
3. **把 IP 当判据**：Cloudflare 前置时所有租户域的 A 记录都是 CF 段，IP 相同/不同都不能证明或否证「同系统」。判据只能用构建指纹与 Cookie 名。
4. **FOFA 语法**：`header=` 要匹配完整头行，Cookie 名含特殊字符时加引号；`qbase64` 必填（`q` 参数在新版 API 已废弃）。
5. **把「同产品不同版本」误判成「同一套代码」**：必须用 ④ 的 chunk 名交叉验证；只有 header 命中的只能叫「同产品」。
6. **CT 子域直接拿去打**：很多是历史残留、不解析、或属于另一个内网命名空间；先 dig 再谈访问。

## 4. 影响与边界

- 本条记录的是**暴露面事实**：共享部署 + 租户可枚举 + 内部子域泄露。
- 它本身不构成非预期访问；真实影响取决于后续是否在**获授权**的租户域上重放管理端路由。
- 实操红线：未确认授权前，只对目标域本身发请求；对兄弟租户站只做「列出来」，不发业务请求、不登录、不写入。