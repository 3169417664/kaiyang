# 免 CF 源站域 + Host 碰撞触达同源站其它线路 vhost（mm555.co -xy8 批次实证）

## 适用
同租户批次里，某些线路域套 CF（NNNNN-xxx.mm555.co），但姊妹线路域/源站域（cNN-XX.cdn-solutions.co 或部分线路域）DNS 直接 CNAME 到源站 IP、不套 CF。此时无需过任何 CF 挑战，可用 Host 头碰撞触达同源站上的其它线路 vhost。

## 方法
1. `dig +short <免CF域>`：CNAME→源站域名→A 记录即源站 IP；响应头无 cf-ray/server=nginx 即确认直连源站。
2. 判 vhost 是否同落（US 出口即可，按 kb 7209 判据）：
   `curl -sk --noproxy '*' -H 'Host: <目标线路域>' https://<免CF域>/ -w '%{http_code} %{size_download}'`
   - 403/11566B「暂时不能在您所在的地区」= vhost 在本源站且业务在线（geo 封 US）
   - 200/0 text/plain = default server，vhost 不在本机
   - 对照未知 Host 恒 200/0，判别器才有效
3. 免 CF 直达业务页（需干净 CN/HK 出口）：`curl -sk -x socks5://<CN出口> -H 'Host: <目标线路域>' https://<免CF域>/` → 预期 200 + 用户/管理员登录页，全程零 CF。

## 实测结论（2026-11-14，30107071-xy8.mm555.co→216.250.97.6）
- 该域为管理员登录线路（身份 Host → 200/8364B「管理员登录」）；目标用户线路 9299967204-xy8 同落此源站（US→geo 页 11566B；CN socks5→200/7974B 用户登录）。
- 源站仍有 geo（封 US 放行 CN）+ 登录失败 IP 黑名单（403/~11609B「已被限制」，先于 geo）两层，kb 7219 oracle 原样适用；黑名单按线路/源站独立维护（111.201.120.53 在目标线 CF 路径 clean、在此源站已被烧）。

## 坑
- socks5 免费代理用本地解析（socks5://）而非 socks5h://：实测该类代理远程 DNS 解析失败（socks5h 000、socks5 200）。
- 免费 CN/HK 出口存活窗口常 <5 分钟（筛出 clean 后 1 分钟内即死过），用前先单发验证；screen.py 一轮 ~4 分钟。
- SNI 与 Host 可分离：curl -H 'Host: X' https://Y/ 时 SNI=Y、路由按 Host=X（nginx server_name 按 Host 头），共享泛证书下无告警。