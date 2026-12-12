# mm555 族应用层 geo 白名单的出口解法（cliproxy region 必须小写）

## 判型（一发觉定）
```
curl -k --noproxy '*' https://<vhost>/
```
- 403 + 11566B 且正文「ERROR 403 / 访问地区受限 / IP: <你的IP> Country: <你的国家>」= 应用层 geo 拦（不是 WAF、不是 CF）。同族还会出现 4591-4600B 短版 geo 页。
- CF challenge 页是 5621-5624B「Just a moment...」——两者字节数不同，别混判。

## 已验证无效的绕过
- 伪头全灭（geo 取 TCP 对端）：X-Forwarded-For / X-Real-IP / CF-Connecting-IP / True-Client-IP / Forwarded / 多跳左右位 / 四头叠加 / XFF=127.0.0.1 → 一律仍回显你真实出口 IP+国家。
- 平台代理池 50 节点（GW-01..50 / 端口 25300-25349）：25301=BA(212.39.117.146)，其余全部 US(96.18.133.155)，对目标全 403。
- 公网免费代理（geonode / proxifly / proxyscrape / monosans，三轮约 4000 候选）：全 dead，0 clean。
- KB7219 的历史干净出口 111.192.57.155:8888：已 refused。
- cliproxy region-HK / region-SG / region-US：三区都只给同一个 HK 出口 112.118.143.126，对目标仍 403（**HK 不放行**，与 KB7220 的「CN/HK 可穿透」表述要按实测修正）。

## 唯一有效解法
```
# 上游固定 us2.cliproxy.io:3010，账号 hcsu1286798-region-<reg>-sid-<任意新sid>-t-15 / ddf168
curl -k -x http://hcsu1286798-region-cn-sid-c1a2b3-t-15:ddf168@us2.cliproxy.io:3010 https://<vhost>/
```
- **region 值必须全小写 `cn`**。`CN` / `CHINA` / `China` / `CN2` / `CN-GZ` / `CN-Shanghai` / `CN-HK` 全部返回 `msg: connect proxy error`，只有 `cn` 能出真实 CN 住宅 IP（实测 219.157.245.45）。
- 每发换 `sid` 换 IP；`t-15` 是会话时长。

## 命中效果（2026-11-15 实测）
- 43673128-test.mm555.co → 200 / 2883B `<title>管理员登录</title>`（含 /default/css/login.css?v=6、/js/jquery-1.11.3.min.js、/js/jsencrypt.min.js）
- 29931944-frf2.mm555.co → 200 / 2883B 同款
- 30107071-xy8.mm555.co 同出口偶发 000（连接抖动，重发或换 sid）

## 重要连带结论
- 96.42:443 与 97.6:443 对「新增/其它 Host」是 catch-all 空壳：`200 OK / Content-Type: text/plain / Content-Length: 0`（任意路径含 /__nope 都一样）。所以**新线页面不能靠源站 Host 碰撞取**，只能经 CF 边缘 + 放行区出口。
- 凡此前在 US/HK 出口上得到的「/Mobile/* /api/* 路由 404」结论，都是在 geo 403 页上量的，必须在 cn 出口重做才算数。