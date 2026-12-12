## 适用条件
- nginx 存在仅以 server_name（如 127.0.0.1 / localhost / internal）匹配的 server 块；
- 该块用 location 暴露 /nginx_status（http_stub_status_module）且无 allow/deny + auth_basic。

## 判据（差分基线）
同一条路径换 Host：命中块返回 200 + text/plain 计数；其它 Host 落到默认 server 返回标准 404，长度不同。

## 命令
```bash
IP=154.208.186.15
# 命中
curl -s --noproxy '*' -D - -H 'Host: 127.0.0.1' http://$IP/nginx_status
# 阴性对照（长度/状态应不同）
curl -s --noproxy '*' -o /dev/null -w '%{size_download}:%{http_code}\n' -H 'Host: zz-none.invalid' http://$IP/nginx_status
# 实时性：间隔采样 accepts 单调递增
# 同一实例判定：多 IP 背靠背采样，计数差 0-2 即同一 nginx
```

## 能力边界（实测结论）
- 此类内部块通常是静态错误页目录：`/` 返回 200/138B 的伪 404 文件、`/50x.html` 200；其余路径 404；
- 路径穿越（../etc/passwd、..%2f、%2e%2e/）→ 400（nginx 归一化拦截）；
- POST/OPTIONS/TRACE → 405；query/尾斜杠/编码变体只回同一计数，无可控参数；
- 443 用 Host/SNI 伪装 127.0.0.1 通常不命中（404 应用页）。

## 横向扩展（Host 头可控时）
对候选 server_name 列表逐个请求 `/`，与默认基线逐字节比对（长度+状态），差异即新 vhost。可用于找仅内部可达的管理面板；若只翻出已知站点则判定无扩展面。

## 坑
- 别把 server_name 当访问控制；修复应加 `allow 127.0.0.1; deny all;` 或迁到管理网。
- 阴性结论要写清证伪条件（存在任一 (Host,path) 返回 200 且有实质内容或可写，则“不可扩展”不成立）。