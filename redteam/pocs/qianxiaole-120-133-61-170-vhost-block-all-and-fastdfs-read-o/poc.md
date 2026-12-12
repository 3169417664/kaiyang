# 120.133.61.170 边缘源 IP 级封禁：全 vhost 403:1490（三端口同构）

## 前置条件
- 当前平台出口 IP（已被边缘 WAF m5 封禁）。
- 候选 vhost 清单：FOFA `ip="120.133.61.170"` 全量 193 条 / 去重 107 vhost（含 www 域、src/img FastDFS 镜像、api、channela-j、hera、apollo 等）。

## 复现命令
```bash
# 1) 本机直连（必须 --noproxy '*'，环境代理当轮不可用会得 000）
curl -sk --noproxy '*' -m 15 \
  -H "Host: www.qianxiaole.com" \
  -A "Mozilla/5.0 ... Chrome/130" \
  -o /dev/null -w "%{http_code}:%{size_download}\n" \
  https://120.133.61.170/
# 期望：403:1490，HTTP/1.0 自定义 403 模板页（f3f3f4 背景）
# 2) 批量 Host 碰撞：107 个 vhost × 80/443/8443 → 107/107 全部 403:1490，带/不带浏览器 UA 无差
# 3) 端口面：naabu 全端口扫描，仅 80/443/8443 开放
#    （无 FastDFS tracker 22122 / storage 23000 公网映射）
# 4) 对照判据：同批 Host 打 103.41.0.227:443 → 差异化业务响应
#    （admss 200:110 JSON、channela 200:350、hera 403:548 nginx、apollo/daas 502）
```

## 判据
- 同质 403:1490 × 全 vhost × 全端口 = 出口 IP 级封禁（被墙），不是站点下线。
- 103.41.0.227 源站直连同 Host 有差异化响应 → 证明 120.133.61.170 是边缘层封禁。
- 换出口 IP 才可重访该宿主面；替代路径：走 103.41.0.227 源站直连（--noproxy '*' + Host 头）。

## 失败常见原因
- curl 未加 --noproxy '*'：走记录代理当轮全节点不可用 → 000，误判为站点不可达。
- 误把 403:1490 当「站点下线」：必须先做源站 IP 对照实验。
- FastDFS 22122/23000 公网未映射，tracker/storage 直连路线不通。

## 附：src/img FastDFS 源站直连为纯只读镜像
- 103.41.0.227 + Host=src：已知文件 200:29418；目录 POST/PUT/DELETE 全 302:154；随机名 302→/404→404:4208。
- /group1/M00/ 系列无写/列原语，别再尝试。