# EasyImage 2.8.5 后台登录面暴露 + 精确版本泄露（含上传面证否）

## 0. 适用与前置
- 目标为 EasyImage / EasyImages2.0（PHP 简单图床，常见 openresty 前置，单文件部署，后台 `/admin/index.php`）。
- 无需任何凭据；只需目标 443 可达。
- **必须直连**：`curl -k -4 --noproxy '*'`；有源站 IP 时用 `--resolve <host>:443:<origin_ip>` 钉住，避免 CDN/WAF 与 mitm 代理改写（走平台代理常见 TLS EOF → code=000 假阴性）。
- 目标可能同时存在「公网 CDN 面」与「无 CDN 真实源站」。两边都要打：源站用于口令强度/CVE 定向（不受 CF 频控），公网面用于确认暴露面对外真实存在。

## 1. 主判据一：后台登录页匿名可达
```bash
H=pic.example.com; IP=<origin_ip>
curl -sS -k -4 --noproxy '*' --resolve $H:443:$IP \
     -D hdr.txt -o ei_admin.html https://$H/admin/index.php
curl -sS -k -4 --noproxy '*' --resolve $H:443:$IP \
     -o /dev/null -w 'admin/= %{http_code} %{size_download}\n' https://$H/admin/
```
判据（三条全中才算成立）：
- `HTTP/2 200`，`content-length` 固定（本例 14907，页面 HTML 的 md5 稳定）；
- 页面是**完整登录表单**，含 `name="user"` / `name="password"`（另有 `md5_password` 隐藏域）+ `name="code"` 图形码 + `<img src="../app/captcha.php">`；
- 无 `401/403`、无 `WWW-Authenticate`、无跳转到统一鉴权域。

`/admin/`（无 index.php）返回同样大小即说明是目录默认页直达。
注意：公网 CDN 面返回的 body 会比源站大（本例 14907 → 15555），是边缘注入导致，**不要用体积不同判断为不同站点**，用页面内容 hash/关键字判断。

## 2. 主判据二：精确版本泄露 → 落 CVE 区间
```bash
grep -oiE 'EasyImage[^<]{0,20}|EasyImages2\.0' ei_admin.html | sort -u
```
本例输出：
```
EasyImage
EasyImage 2.8.5          ← console.log("%cEasyImage 2.8.5", ...) 明文
EasyImages2.0/pull/163
```
- 版本号不在 HTML 可见文本里，而在 `<script>` 的 `console.log("%cEasyImage 2.8.5", "background:...")` 彩蛋行，grep 必须扫全文而不是只看 body text。
- 判定：版本 ≤ 2.8.7 即落 CVE-2026-116223（`app/del.php` hash 权限管理缺陷，patch `b12cb67d447bcbb67e21c8f011d0f5638229760c`）影响区间。
- 同时可枚举的敏感入口：`/app/reset_password.php`（本例 200/11650B，可匿名打开重置密码表单）、`/app/DMCA.php`（200）、`/public/static/crypto/SHA256.js`（前端 MD5/SHA256 口令预处理，说明登录口令是客户端先哈希再提交，爆破脚本要匹配该变换）。

## 3. 上传面判否（重要：避免误报为「匿名任意文件上传」）
按顺序做三发，才能区分「接口不存在」/「缺字段」/「Token 强校验」：
```bash
printf '\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x06\x00\x00\x00\x1f\x15\xc4\x89\x00\x00\x00\nIDATx\x9cc\x00\x01\x00\x00\x05\x00\x01\r\n-\xb4\x00\x00\x00\x00IEND\xaeB`\x82' > t1.png

# ① 单 image 字段
curl -sS -k -4 --noproxy '*' --resolve $H:443:$IP \
  -F 'image=@t1.png;filename=probe.png;type=image/png' https://$H/api/index.php
#   → {"result":"failed","code":204,"message":"没有选择上传的文件"}   （还没进 Token 分支）

# ② file + image 双字段（关键：逼出 Token 分支）
curl -sS -k -4 --noproxy '*' --resolve $H:443:$IP \
  -F 'file=@t1.png;filename=probe.png;type=image/png' \
  -F 'image=@t1.png;filename=probe.png;type=image/png' https://$H/api/index.php
#   → {"result":"failed","code":202,"message":"Token Error"}        ← 判据

# ③ Token 猜想矩阵（均为同构 202 才算强校验）
for t in "" "token=" "token=123456" "token=admin" "token=easyimage" "token=null"; do
  curl -sS -k -4 --noproxy '*' --resolve $H:443:$IP \
    "https://$H/api/index.php?$t" -F 'image=@t1.png;filename=probe.png;type=image/png'
  echo
done
#   → 6/6 逐字节同构 {"result":"failed","code":202,"message":"Token Error"}
# 另测 sign=<epoch> / sign=随机串（非 token 等价物）→ 仍 202；/app/upload.php 同分支。
```
结论口径：**上传 API 存在服务端 upload Token 强校验，匿名任意文件上传不成立**。形态差异（204「没有选择上传的文件」vs 202「Token Error」）是判断是否进入 Token 校验分支的唯一可靠信号；只发单字段会停在 204，**极易被误判为「接口不接受上传」而放过**，反之只看到 202 也不要当成漏洞。

## 4. 安装面判否（排除未初始化接管）
```bash
curl -sS -k -4 --noproxy '*' --resolve $H:443:$IP \
     -o /dev/null -w 'install=%{http_code} %{size_download}\n' https://$H/app/install/
```
本例 `404 153`（安装目录已关闭，不能重装接管）。若返回 200 且出现安装向导，则升级为 independent 高危发现，需单独成条。

## 5. 常见失败原因（按概率排序）
1. **走了代理**：平台 mitm/本地代理对该类域名 TLS 握手 EOF，curl `code=000`，全阴性 → 必须 `--noproxy '*'`；DNS 不稳时 `--resolve` 钉源站。
2. **没带 `-4`**：域名有 AAAA 且 IPv6 不通，会得到连接超时而非 200/404。
3. **只看 `<title>`**：该后台 title 是 `img`，不含 EasyImage；版本在 `console.log` 彩蛋里，必须 grep 全文。
4. **只发单字段 multipart**：停在 `204 没有选择上传的文件`，误判「上传面不存在」；必须 file+image 双字段。
5. **把 CDN 面的 body 体积当基线**：源站 14907 vs CDN 面 15555，两者都是同一应用，判据用页面关键字符串而非纯字节数。
6. **`--resolve` 写成 HTTP 端口或漏 `-k`**：源站证书 CN 常与域名不匹配，必须 `-k`。

## 6. 影响与定级边界
- 成立部分：后台登录入口对匿名者完全可达（无 IP 白名单/无 Basic Auth 前置）+ 版本精确泄露且落已知 CVE 影响区间 + 重置密码入口可达 → 验证者可直接做口令凭据强度验证与 CVE 定向。
- 不成立部分（本条明确不主张）：匿名任意文件上传（202 Token Error 挡死）、安装/重装接管（404）。
- 未取得后台会话、未上传文件、未读业务数据 ⇒ 定 **medium**。若后续口令验证命中，按「后台管理权限」另立条目，不与本条混算。
- 若源站与主业务站同机共享（同一 IP 承载多品牌域名），登录面暴露的价值随之后台凭据命中而放大（可获得图片存储与站内引用能力），但仍需凭据才能升级。

## 7. 证伪条件
- `/admin/index.php` 返回 401/403/404，或页面无登录表单 → 后台暴露不成立。
- 页面版本非 2.8.5（或 >2.8.7）→ CVE-2026-116223 区间判定需重算，本条降级为纯入口暴露。
- 带 file+image 双字段仍回 204「没有选择上传的文件」而非 202 Token Error → Token 校验不成立，上传面需重新评估。

## 8. 修复建议
- 后台入口加 IP 白名单或 Basic Auth 前置（当前源站与公网面均无）。
- 升级 EasyImage 至 2.8.7 之后（patch `b12cb67d447bcbb67e21c8f011d0f5638229760c`）。
- 移除页面 `console.log` 版本彩蛋；图片服务与主站源站分离部署；`/app/reset_password.php` 加访问控制。