# CyberPanel 8090 内置 phpMyAdmin：静态分发文件匿名可读 → 精确版本 + MySQL 管理面泄露

## 一句话

CyberPanel（lscpd，8090/TCP）内置的 phpMyAdmin 登录入口由 CyberPanel SSO 接管（`/phpmyadmin/` → 302 → `/phpmyadmin/phpmyadminsignin.php` → 302 → `/base/` → 302 → `/`），但 `/phpmyadmin/` 下的**静态分发文件未做访问控制**：`package.json` / `ChangeLog` / `README` / `doc/html/index.html` 全部匿名 200，直接给出 phpMyAdmin 精确版本 5.2.1，并证明 MySQL/MariaDB 管理面真实存在。同机 80/tcp 的 LiteSpeed 默认 vhost 还会以 `x-powered-by: CyberPanel-OLS/2.5.7` 明文交出面板自身版本。

## 前置条件

- CyberPanel 面板端口（默认 8090/TCP）公网可达；本实例同机 80/443 由 LiteSpeed 承接，5432 filtered、仅 8090 通。
- 零账号、零 Cookie、零 Token。
- 面板为自签证书 ⇒ `curl -k`；必须 `curl --noproxy '*'` 直连（走平台 mitm 代理会被改写 / TLS EOF，是最大假阴性来源）。
- 与 phpMyAdmin 具体 CVE 无关：本缺陷是「静态分发文件未鉴权」，版本号只是后续定向验证的锚点。

## 复现步骤

### 0) 先确认「门在位」（避免把 SSO 重定向误判为目录不存在）

```bash
H='https://<panel_host>:8090'
curl -sS -k --noproxy '*' -D - -o /dev/null "$H/phpmyadmin/"
```

```
HTTP/1.1 302 Found
Location: https://<panel_host>:8090/phpmyadmin/phpmyadminsignin.php
# 继续跟随为 302 → /base/ → 302 → /（登录被 CyberPanel SSO 接管）
```

同时可确认面板终端也受保护：

```bash
curl -sS -k --noproxy '*' -D - -o /dev/null "$H/terminal"
# 期望：302 Location: /（未认证不可达）
```

### 1) 版本四连（交叉验证，排除伪造 package.json 的误判）

```bash
for f in package.json ChangeLog README doc/html/index.html; do
  printf '%-24s ' "$f"
  curl -sS -k --noproxy '*' -o "pm_$(echo $f | tr '/' '_')" \
    -w '%{http_code} %{size_download}\n' "$H/phpmyadmin/$f"
done
```

实测回显（2026-11-12 06:0x UTC）：

| 路径 | 状态 | 体积 | 正文关键内容 |
|---|---|---|---|
| `/phpmyadmin/package.json` | 200 | 2787 | `{"name":"phpmyadmin","version":"5.2.1","engines":{"node":">=10"}}` |
| `/phpmyadmin/ChangeLog` | 200 | 71006 | 首行 `phpMyAdmin - ChangeLog`，版本段 `5.2.1 (2023-02-07)` |
| `/phpmyadmin/README` | 200 | 1520 | `phpMyAdmin - Readme` … `Version 5.2.1` |
| `/phpmyadmin/doc/html/index.html` | 200 | 15118 | `<title>… phpMyAdmin 5.2.1 doc …</title>` |

```bash
grep -o '"version":"[^"]*"' pm_package.json
head -5 pm_ChangeLog
grep -i 'Version' pm_README
grep -o '<title>[^<]*' pm_doc_html_index.html | head -1
```

### 2) 版本一致性佐证

```bash
curl -sS -k --noproxy '*' -I "$H/phpmyadmin/package.json" | grep -i last-modified
# Last-Modified: Tue, 07 Feb 2023 15:26:36 GMT  ← 与 5.2.1 发布日 2023-02-07 吻合
```

### 3) 增量：面板自身版本明文泄露（CyberPanel-OLS/2.5.7）

80/tcp 的 LiteSpeed 默认 vhost 对不存在的 Host/路径返回 404，但响应头带面板版本：

```bash
curl -sS --noproxy '*' -D - -o /dev/null http://<origin_ip>/ -H 'Host: <任意不存在域名>'
```

```
HTTP/1.1 404 Not Found
server: LiteSpeed
x-powered-by: CyberPanel-OLS/2.5.7
```

判据：80/tcp 有 LiteSpeed 响应且 `x-powered-by` 含 `CyberPanel-OLS/<x.y.z>`。

## 判据

同时满足即成立：

1. `/phpmyadmin/` 本体 302 到 SSO 登录页（说明登录面是有门的，不是整目录裸奔）；
2. 至少一条静态分发文件匿名 200 且正文给出可直接对照上游 release 的精确版本号；
3. 两条以上来源互相印证（package.json + ChangeLog / README / doc），且 `Last-Modified` 与该版本发布日一致；
4. （增量）80/tcp 响应的 `x-powered-by` 给出 CyberPanel 面板自身版本。

## 失败时的常见原因（假阴性清单）

1. **不加 `-k`**：自签证书校验失败 → curl 返回 000 / SSL error，被误读成「文件不存在」。
2. **走了代理**：响应被改写或 TLS 握手 EOF → 全阴性；必须 `--noproxy '*'`。
3. **只测 `/phpmyadmin/`**：拿到 302 就判「没有」——302 是 SSO 重定向，必须继续测具体静态文件名。
4. **换了别名路径**：部分部署改 `/phpMyAdmin/`、`/pma/` 或用 vhost 别名；先确认面板指纹（lscpd 版本、8090 端口、`/base/` 路径）再枚举。
5. **运维改写过 package.json**：只用单一文件下结论会误判；必须 ChangeLog + README + doc 三处交叉。
6. **80 端口 Host 命中真实 vhost**：会返回业务页而非默认 404，换不存在 Host 或直接 IP 访问。

## 情报价值（拿到之后做什么）

- **版本定向**：精确版本（phpMyAdmin 5.2.1 / CyberPanel-OLS 2.5.7）可直接对照上游安全公告做定向验证，不必盲打。
- **面存在性确认**：证明该主机上 MySQL/MariaDB 管理面真实存在、且挂在 CyberPanel 之后——后续若获得 DB 凭据/弱凭据验证面，落点即为 `/phpmyadmin/`。
- **排除错误假设**：本机 5432 filtered、443 closed ⇒ pgAdmin / CloudBeaver / 裸 PostgreSQL 方向不成立，不要在该方向继续投入。

## 脱敏说明

正文只保留技术要素；原始主机与 PTR 仅记录于条目元数据（asset_target / verified_note），不写入本正文。