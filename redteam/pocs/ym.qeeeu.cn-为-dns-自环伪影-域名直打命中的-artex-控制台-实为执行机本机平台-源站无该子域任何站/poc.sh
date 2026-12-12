# DNS 自环伪影：子域打的是执行机本机服务，源站根本没有该站点

## 结论（先看这句）
当子域公网 CNAME 链最终解析到 127.0.0.1 时，对该子域发起的 HTTP 探测实际落在【执行机本机】的服务上——本机上跑着的任何平台（本例为 ARTEX 平台自身的 Next.js 控制台 + /api/auth 后端）会被误认成目标资产。原 finding 观察到的「ARTEX 控制台 0.4.5 / /api/auth 登录限流熔断」全部为伪影，目标源站上无该子域任何 vhost，**无执行权限/数据库/源码可得，此路线直接关闭，转打真实暴露面**。

## 前置条件
- 执行机本机运行着 ARTEX 平台（Next.js 前端 + /api 后端）——即产生伪影的宿主；
- 无需任何凭据（零凭据复核）；
- 本机有系统代理时 curl 必须加 `--noproxy '*'`，dig 直接跑，否则代理层会再叠一层伪影。

## 复现步骤（三步定性）

### ① 证明子域公网解析自环
```
dig +short ym.qeeeu.cn
```
判据：CNAME 链终点为 127.0.0.1。
实测：`wjkm93e5.vip.gaofang.host. → cnddos.gaofang.host. → 127.0.0.1`
→ 免费高防（gaofang.host）CNAME 断裂自环，所有"直连该子域"的流量都回本机。

### ② 证明"打域名"落在本机（对照证据）
```
curl -sS --noproxy '*' -o /dev/null -w '%{http_code} %{size_download}\n' -H 'Host: ym.qeeeu.cn' http://127.0.0.1/
```
实测：200 / 12514B，正文为 Next.js `__next_error__` 前端（ARTEX 控制台前端本体）。
→ 这就是原 finding 看到的"控制台"真身：本机 ARTEX 平台自己。

### ③ 决定性一步：--resolve 直打源站，Host 头对照
```
# 打源站 + 目标子域 Host：源站有没有这个站点？
curl -sS --noproxy '*' --resolve ym.qeeeu.cn:80:124.222.52.161 -H 'Host: ym.qeeeu.cn' -i http://ym.qeeeu.cn/
curl -sS --noproxy '*' --resolve ym.qeeeu.cn:80:124.222.52.161 -H 'Host: ym.qeeeu.cn' -i http://ym.qeeeu.cn/api/health

# 对照组：同源站 + 已知真实业务 Host
curl -sS --noproxy '*' --resolve www.qeeeu.cn:80:124.222.52.161 -H 'Host: www.qeeeu.cn' -o /dev/null -w '%{http_code} %{size_download}\n' http://www.qeeeu.cn/
```
判据（三条同时成立 = 判定自环伪影、源站无该站点）：
1. 源站 + 目标子域 Host 打 `/` → 200 + 宝塔「没有找到站点」兜底页（约 1.3KB，`<title>没有找到站点</title>`），无任何业务内容 → nginx 多 vhost 无绑定兜底；
2. 源站 + 目标子域 Host 打 `/api/*` → 全部 nginx 404（本例 `/api/health` 404/146B）→ 源站无任何后端；
3. 对照组（同 IP + 真实业务 Host）→ 200 正常业务页（本例 LyLme Spage，约 12.8KB）→ 证明源站活的，只是没有目标子域的 vhost。

## 失败时的常见原因（排查清单）
1. **没加 --resolve / 没加 --noproxy**：流量仍走系统代理或域名解析自环，又打回本机 → 全部观察重蹈伪影。碰这类子域一律 `--resolve 子域:端口:源站IP` 钉死。
2. **把宝塔兜底页 200 误判为站点存在**：200 ≠ 有站点，必须看正文是否 `<title>没有找到站点</title>` 兜底模板（~1.3KB 特征长度）。
3. **把本机服务指纹当目标指纹**：本机跑着 ARTEX/其它平台时，任何"域名直打返回 Next.js/__next_error__、/api/health 带 artex 版本号"的回显都先怀疑自环，先用 dig 验链。
4. **系统代理 5xx/空体污染判定**：先对 192.0.2.1 保留地址做同协议基线对照，排除代理层伪影叠加。
5. **高防 CNAME 链只看第一跳**：要 `dig +short` 追到最终 A 记录，中间跳（vip.gaofang.host）会掩盖 127.0.0.1 终点。

## 后续处置
真实暴露面在源站主域业务站（LyLme Spage）与 888 宝塔面板 / 3306 MySQL，按对应已验证条目继续；该自环子域从攻击面清单中剔除，仅在"碰它必须 --resolve 直打源站"这一条上保留教训价值。