# Dufs/WebDAV 文件服务器匿名读取面 + 鉴权门控面（actuator 泄露内网主机公网可达）

## 定性
actuator（Spring Boot `/actuator` 匿名暴露 + self href 泄露 nginx 反代后内网后端地址）给出的"内网"主机 54.169.220.9 实为公网可达：naabu 仅 80 开放（9000 被防火墙挡）。其 80 端口跑 Dufs/WebDAV 文件服务器（nginx 前置，`Dav: 1,2,3`）。

两面对照构成未授权面：
- **匿名可读面**：`/dufs-files/public/**`（真实行为热力图 jpg）、根目录 `GET /` 目录列举。
- **鉴权门控面**：`/dufs-files/private/`、`/dufs-files/359/`、`/dufs-pending/`、`/dufs-check.txt` 及全部写操作（PUT/DELETE）→ `401` + `Digest realm="DUFS"` / `Basic realm="DUFS"`。
- **附加泄露**：匿名 `PROPFIND /`（Depth:1）返回 207，暴露 GET 列表隐藏的受保护条目名 `dufs-pending/`、`dufs-check.txt`。

## 复现命令（按序执行并记录回显）
见 usage 字段，逐条 curl 执行，判据即状态码 + 响应头 + body 特征。

## 证据链（2026-11-13 16:43–16:47 UTC，经记录代理 127.0.0.1:8788）
1. `GET /` → 200, Server: nginx, `<title>Index of /</title>` 列 `dufs-files/`。
2. `OPTIONS /` → 200, `Dav: 1, 2, 3`, Allow 含 PUT/DELETE/PATCH/PROPFIND/COPY/MOVE/CHECKAUTH/LOGOUT。
3. `GET /dufs-files/public/forever/heatmap-image/2026-11-10/275/ed94e577b06f42a0b91295fdf8a60c12/xw_20261110182719.jpg` → 200 70.30KB image/jpeg；`/2026-11-13/275/23fd1c8436ba4a55b1969f2a0d028d71/favicon.jpg` → 200 1.31KB。
4. `GET /dufs-files/private/`、`/dufs-files/359/`、`/dufs-pending/`、`/dufs-check.txt` 全部 401（`Www-Authenticate: Digest realm="DUFS"` + `Basic realm="DUFS"`）；匿名 `PUT /` → 401。
5. `PROPFIND /` Depth:1 → 207 Multi-Status，含 `/dufs-pending/`、`/dufs-files/`、`/dufs-check.txt`。
6. naabu 扫 54.169.220.9 仅 80 开放。

## 利用价值与下一步
- 已确认的匿名读取面可批量拉取 public 前缀文件（行为热力图等真实数据）。
- 私有/写面被 Digest+Basic 门控，下一步方向：若能从同任务其它泄露（actuator heapdump/env、前端硬编码、弱口令）拿到 DUFS 用户名密码，则可解锁 private/359/pending 读取与 PUT/DELETE 写操作，进而尝试向 webroot 写入托管内容。当前未取证凭据，故定级 medium。