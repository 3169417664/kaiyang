# 后台管理 SPA 静态包跨 vhost 匿名暴露 + 完整 API 契约提取（判据：跨主机 md5 一致）

## 一、适用与前置

- 场景：已知某站（本例下单站 `buy.<主域>`）同 IP 存在多个"功能名"子域（`admin.` / `manage.` / `console.` / `api.` 等），怀疑后台被复用/漏配鉴权。
- 凭据要求：**零** Cookie、零 Token、零 Sign。
- 网络要求：必须能直连目标（`curl --noproxy '*'` 或 `requests(trust_env=False)`）。这类灰产/代充站点对平台 mitm 代理常 TLS 握手 EOF（curl 返回 000），**走代理得到的是假阴性，不是目标不可达**。
- 节奏：串行 ≥1.5s/发，避免触发托管方风控。

## 二、复现步骤

### 0) 先把兄弟 vhost 归并到同一 IP

```bash
DOM=<主域>; HOSTS="admin manage console api buy"
for h in $HOSTS; do printf '%-10s ' "$h"; getent ahostsv4 "$h.$DOM" | awk 'NR==1{print $1}'; done
# 判据：全部同一 A 记录 ⇒ 同一台/同一托管，才值得做下面的横向对比
```

### 1) 主判据：多台取同一后台 SPA，跨主机逐字节一致

```bash
for h in admin manage console api buy; do
  curl -sS -k --noproxy '*' --max-time 20 "https://$h.$DOM/template/admin/" -o "s_$h.html" -w "$h %{http_code} %{size_download}\n"
done
md5sum s_*.html
```

命中形态（本例实测值，会随构建轮换，**不要抄死**）：

| 主机 | 状态 | 字节 | md5 |
|---|---|---|---|
| admin / manage / console / api / buy | 200 | 65,599 | `6eba3678c917…`（四台 + buy 完全相同） |

判据 = **跨 vhost 的 Content-Length 与 md5 完全一致**。单发 200 只能说明"静态目录存在"，不能说明"是同一套后台"。

### 2) 次判据：manifest 指纹（快速确认产品）

```bash
curl -sS -k --noproxy '*' "https://console.$DOM/template/admin/manifest.json" -D - 
# 本例：200 / 587B / md5 835783a3ddf1
# {"name":"卡速售后台管理系统","short_name":"Kss Admin Pro"}
```
只在部分子域取到 manifest 也算命中——反而更能说明静态包是按 vhost 复制/复用的。

### 3) 取主 bundle，抽完整后台 API 契约

```bash
# 从 /template/admin/ 的 HTML 里找 <script src=.../app.<hash>.js>
curl -sS -k --noproxy '*' "https://admin.$DOM/template/admin/" -o idx.html
grep -oE '/template/admin/static/js/[a-zA-Z0-9._-]+\.js' idx.html | sort -u
curl -sS -k --noproxy '*' "https://admin.$DOM/template/admin/static/js/app.06df4ddc.js" -o app.js   # 本例 1,529,824B
grep -oE '"/(login|register|is_captcha|sendCode|checkCode|publicKey|sys_config|info|userInfo|logout|refreshToken|router/ruleList|cacheClear|serve/[a-z_]+)"' app.js | sort -u
grep -oE '(loginRSA|tokenTableName|routesWhiteList)[^,;]{0,80}' app.js | head
```

本例拿到的高价值契约（可直接交给后续口令/验证码/上传线路）：

- 认证：`/login`、`/register`、`/is_captcha`、`/sendCode`、`/checkCode`、`/publicKey`、`/refreshToken`、`/logout`、`/userInfo`
- 系统/运维：`/sys_config`、`/info`、`/router/ruleList`、`/cacheClear`、`/serve/get_version`、`/serve/update_sys`、`/serve/upgrade_sys`
- 前端配置：`config.loginRSA=false`（口令明文提交）、`tokenTableName=admin-token`、`routesWhiteList` 含 `/register`（注册口对未登录开放）

### 4) 关键排除步：确认动态业务面是否就在这批主机上

```bash
for h in admin manage console api; do
  for p in / /admin/ /index.php; do
    curl -sS -k --noproxy '*' "https://$h.$DOM$p" -o "d_${h}_$(echo $p|tr / _).html" -w "$h$p %{http_code} %{size_download}\n"
  done
done
md5sum d_*.html | sort
```

本例全部为 **200 / 1,553B / md5 `be5d28f1e1a2`**，标题 `<title>温馨提示:该网站暂时无法访问</title>`。

判读要点（必须逐条排除，否则会把静态 200 误报成"后台可访问"）：

- 不是 404 → 域名/vhost 存在；
- 不是前台 SPA 兜底（本例前台 SPA 是另一套 33,501B）→ 不是 catch-all；
- 不是登录门（42B JSON / 401 一类）→ 不是应用级鉴权层；
- 而是**托管方统一的挂起页**，且 `/`、`/admin/`、`/index.php` 三条动态路径逐字节同形 ⇒ 该 vhost 的 PHP/后端整体被摘除，**后台 API 不在这批主机上**，去别处（第五处部署）找，不要在静态包主机上死磕登录口。

## 三、判据汇总

1. 多子域 `/template/admin/` 200 且 **md5 相同** ⇒ 横向暴露面成立（同一静态包被多 vhost 复用）。
2. manifest 指纹一致 + bundle 内含完整 API 列表/前端鉴权配置 ⇒ 确认是同一套后台系统，泄露性质为"接口地图 + 客户端鉴权设计"。
3. 动态路径全部落同一挂起页 ⇒ 本主机无后台 API，本条最高只能定 medium，**不得**据此声称取得后台权限。

## 四、常见失败原因

| 现象 | 原因 | 处置 |
|---|---|---|
| 所有子域 curl 返回 000 / TLS EOF | 走了本机或平台 mitm 代理 | `--noproxy '*'`；python 用 `trust_env=False, verify=False`；必要时换国内 HTTP 代理出口 |
| 只有 buy 主机看到后台包 | 只打了主站，没枚举兄弟 vhost | 先按 §0 归并 A 记录，再逐个子域打同一路径 |
| 各子域都 200 但 md5 不同 | 各自独立部署/不同构建 | 不能算"同一包复用"，改按单站信息泄露处理，分别记录 |
| `/template/admin/` 404 | 产品路径不同或后台被改名 | 从首页/登录页 `<script src>` 反推真实静态前缀；试 `manifest.json`、`favicon`、`static/js/app.*.js` |
| 把 200 当后台可登录 | 静态资源本来就不鉴权；动态层可能已挂起 | 必须补 §4 动态面三路径对照，明确"有静态包"≠"有后台权限" |
| 抄死 md5/字节数导致换目标全不命中 | 构建 hash 每次发布都变 | 判据用"多台之间互相一致"，具体值只作本例参照 |

## 五、诚实边界（写报告时照抄）

- 只证明：静态后台 SPA 与完整 API 契约在多个兄弟 vhost 上匿名可读。
- 未取得：任何后台会话、后台数据、管理员口令。
- 该暴露面性质是"接口地图泄露"，与"后台权限"是两件事，severity 保持 medium，不因静态包可读而升级。