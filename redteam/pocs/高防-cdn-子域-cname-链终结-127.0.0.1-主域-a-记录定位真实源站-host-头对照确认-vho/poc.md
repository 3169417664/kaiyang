# 场景
目标子域（本例 ym.<主域>）打不通或返回环回 IP，疑似挂在高防/CDN 后面但配置错误或临时下线。需要定位真实源站并把后续测试固定到「源站 IP + 正确 Host 头」上。

# 前置条件
- 本机 dig / curl 可用；能直连公网。
- 平台代理出口 IP 可能被目标侧拉黑（本例直连 ym 子域返回 403 "xxx:80 is ban"），所有判定请求必须 `--noproxy '*'` + `--resolve` 直打源站 IP。
- 若本机有 fake-ip 型本地代理，DNS 结论要用 dig 直连公共 DNS 交叉验证。

# 步骤
## ① 追 CNAME 链，确认目标子域是否指向环回
```
dig +short ym.<主域> CNAME
dig +short ym.<主域> A
# 逐跳追：
dig +short <CNAME第一跳> CNAME
dig +short <CNAME第二跳> A
```
判据：链条尽头出现 127.0.0.1（或 127.0.0.x）⇒ 该子域当前没有可用入口，高防/CDN 配置错误或已下线，别再对它做连通性测试。

## ② 用主域/兄弟子域拿源站 IP
```
dig +short <主域> A
dig +short www.<主域> A
```
判据：解析出公有云 IP（本例腾讯云段）且不经过 CDN ⇒ 疑似真实源站。

## ③ 验证源站 nginx 是否绑定目标子域（对照组）
```
# A. 目标子域做 Host 打源站 → 期望兜底页
curl -sk --noproxy '*' --resolve ym.<主域>:443:<源站IP> https://ym.<主域>/ -o /dev/null -w '%{http_code} %{size_download}\n'
curl -sk --noproxy '*' --resolve ym.<主域>:80:<源站IP>  http://ym.<主域>/ -o /dev/null -w '%{http_code} %{size_download}\n'
# B. 裸 IP 访问 → 应与 A 一致（同一张兜底页）
curl -sk --noproxy '*' http://<源站IP>/ -o /dev/null -w '%{http_code} %{size_download}\n'
# C. www 兄弟子域做 Host 打源站 → 期望真实业务页
curl -sk --noproxy '*' --resolve www.<主域>:443:<源站IP> https://www.<主域>/ -o /dev/null -w '%{http_code} %{size_download}\n'
```
判据：
- A 与 B 返回一致（200 + ~1.3KB 宝塔「没有找到站点」默认页）⇒ 目标子域在源站 nginx 无 vhost 绑定；
- C 返回真实站点内容 ⇒ 该 Host 才是源站上的真实业务。
- 版本指纹：页面里的 lsvn（base64，如 djIuNy4w → v2.7.0）可拿产品版本。

# 失败常见原因
1. 忘了 `--noproxy '*'`：系统代理按 URL 主机自行解析，--resolve 失效，流量回到 CDN 边缘或吃到代理出口被封的 403。
2. fake-ip 本地 DNS 把 127.0.0.11 之类环回地址也返回：用 dig 直连 1.1.1.1 / DoH 复核，别信系统解析器。
3. 只测了 443：源站可能 80/443 行为不同，两个都测。
4. 高防域名 TTL 短、CNAME 链变化快：结论要标注时间戳，隔天重测。