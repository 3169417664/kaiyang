# 修正版终稿：ym.qeeeu.cn 自环幻象的完整判定链（含 /etc/hosts 干扰项）

## 结论
- ym.qeeeu.cn 公网 DNS（dnspod 权威）CNAME 链 `wjkm93e5.vip.gaofang.host → cnddos.gaofang.host → 127.0.0.1`，域名按系统解析"直连"会命中【执行机自身】的 80 端口；
- 执行机本机跑着平台控制台（nginx/1.18.0 Ubuntu + Next.js 兜底页 + /api/health artex 0.4.5 + /api/auth/*），与 worker 此前记录的"ym 上的 ARTEX 后端"逐字节相同 → 那些观测全是本机幻象；
- 对 /api/auth/login 的凭据尝试实际在打【平台自身登录口】，会触发平台自防御熔断，该方向必须立即停止；
- 执行机 /etc/hosts 含固定项 `124.222.52.161 ym.qeeeu.cn`：本机现在 curl ym 命中源站宝塔默认页（1326B 没有找到站点），与 127.0.0.1 的 ARTEX 页 DIFF，两页面来自不同机器 —— 这说明"本机直连 ym"的结论取决于解析路径（hosts vs 系统 DNS vs 公网 DNS），必须逐条核对；
- 真实暴露面：源站 124.222.52.161（www 主域 LyLme Spage v2.7.0）+ 宝塔 888 面口。naabu 全端口扫描在 80/443 只见宝塔默认页与 LyLme，目标机无任何 Next.js/ARTEX 站点。

## 前置条件
- 执行机本机 nginx 监听 0.0.0.0:80，且系统 DNS 路径解析目标子域到 127.0.0.1；
- 本机有 /etc/hosts 固定项时 curl 走 hosts 优先 —— 复核时务必先 `getent hosts ym.qeeeu.cn` 看实际命中哪个 IP；
- 无需任何凭据。

## 复现步骤（五步，互相佐证）
### ① DNS 层证明：子域解析终点是回环
```
dig +short ym.qeeeu.cn A @111.13.13.35   # 权威 NS
```
实测：`wjkm93e5.vip.gaofang.host. cnddos.gaofang.host. 127.0.0.1`
判据：最终 A = 127.0.0.1 → 该子域在公网层面没有任何真实服务器。

### ② 本机服务指纹对照：所谓"ARTEX 后端"就是本机 80
```
curl --noproxy '*' -s http://127.0.0.1/api/health
# → {"ok":true,"service":"artex","version":"0.4.5"}
nginx -v   # → nginx/1.18.0 (Ubuntu)，与此前记录的 Server 头一致
ss -tlnp   # → 0.0.0.0:80 由本机 nginx 监听
```
判据：本机回显与此前在"ym.qeeeu.cn"上记录的页面/API 逐字节相同 + Server 头即本机 nginx 版本 → 幻象实锤。

### ③ 解析路径核对（防 /etc/hosts 干扰）
```
getent hosts ym.qeeeu.cn      # 看 hosts 是否钉了源站 IP
curl -v http://ym.qeeeu.cn/   # 看 remote_ip 实际是 127.0.0.1 还是 124.222.52.161
```
实测：本机 /etc/hosts 钉 124.222.52.161 → curl remote_ip=124.222.52.161，返回宝塔默认页 1326B"没有找到站点"，与 127.0.0.1 的 ARTEX 页 DIFF → 两个"ym 的页面"来自不同机器，证明存在两条解析路径、结论必须分开归因。

### ④ 源站反证（--resolve 钉死，绕过一切解析路径）
```
curl --noproxy '*' --resolve ym.qeeeu.cn:80:124.222.52.161 -i http://ym.qeeeu.cn/
curl --noproxy '*' --resolve ym.qeeeu.cn:80:124.222.52.161 -i http://ym.qeeeu.cn/api/health
```
判据：返回宝塔"没有找到站点"兜底页 + /api/* nginx 404 → 源站无该子域 vhost 与后端。

### ⑤ 全端口旁证
naabu 全端口扫源站：80/443 只见宝塔默认页与 LyLme，无 Next.js/ARTEX → 目标机不存在 ARTEX 站点。

## 失败/误判常见原因
1. 只 dig 第一跳 CNAME，没追到最终 A = 127.0.0.1；
2. 忘了 /etc/hosts 固定项：本机 curl 命中的 IP 可能不是 127.0.0.1，导致"看起来没自环"或"打到了宝塔默认页就以为 ym 有站点"——必须 `curl -v` 看 remote_ip；
3. 忘加 `--noproxy '*'`：代理层再叠一层伪影；
4. 把本机 nginx/平台指纹（Next.js __next_error__、artex /api/health）当成目标指纹 → 先怀疑自环；
5. 对幻象登录口做凭据尝试 → 打的是平台自身，触发自防御熔断，既无效又污染环境。

## 处置
该子域从暴露面剔除；后续一切"ym 相关结论"先跑 getent/curl -v 核对解析路径；真实攻击面收敛到源站主域业务站 + 宝塔面板/数据库条目继续。