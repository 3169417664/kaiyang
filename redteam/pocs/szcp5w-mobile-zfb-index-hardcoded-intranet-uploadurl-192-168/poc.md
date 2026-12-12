# 会员商城 /mobile/zfb/index 硬编码内网上传服务 192.168.1.2

## 一句话
任意已登录会员可访问的 `/mobile/zfb/index` 页面，HTML 内联 JS 里硬编码 `var uploadurl = '192.168.1.2';`，随后被拼成 `uploadurl+'/upload'` 交给 layui 的 `upload.render()`。这是开发/测试环境残留，公网不可达，属于**内网拓扑信息泄露**，不是可直接利用的上传入口。

## 前置
- 任意已登录会员会话（Cookie: `PHPSESSID=...`；实测自控测试账号 2026-11-13 仍可用）
- 直连：`curl --noproxy '*'` 或 `requests trust_env=False`（平台 mitm 代理会改写 body / TLS EOF）

## 复现
```bash
curl -sk --noproxy '*' -b cj.txt -A "<桌面 Chrome UA>" \
  "https://<HOST>/mobile/zfb/index" -o zfb_index.html
wc -c zfb_index.html          # 实测 10082B
grep -n "uploadurl\|192\.168\.1\.2" zfb_index.html
```

预期命中（实测原文）：
```html
<!-- 第 209 行附近 -->
<script>
  var uploadurl = '192.168.1.2';
</script>
<!-- 第 223 行附近 -->
upload.render({ elem:'#img1', url: uploadurl+'/upload', ... })
```

## 判据
- `200` + 页面体积约 10KB，且源码中出现 RFC1918 字面量 `192.168.1.2`；
- 同站全量 export 检索：该字符串出现 **79 次**，**仅**在 `zfb/index` 系列页面 ⇒ 同一控制器模板的硬编码残留，不是动态下发，也不是 CDN 注入；
- 阴性对照：`curl -sk --noproxy '*' --max-time 5 http://192.168.1.2/upload` 连接超时/不可达（RFC1918 公网不可路由）。**不要**把这步当漏洞验证，它只用于确认「不是现成可用入口」。

## 影响与后续玩法
1. 泄露内网网段（`192.168.1.0/24`）与「存在一条独立内网上传服务」的结构信息，可用于横向时推测目标。
2. 一旦拿到任意 **SSRF / 服务端请求原语**（URL 抓取、回调验证、webhook、图片远程拉取、导入远端文件等），第一发就打 `http://192.168.1.2/upload`，验证内网可达性与上传服务形态（GET 回显、PUT/POST 行为、是否要 multipart）。
3. 若该上传服务无鉴权，可与 SSRF 组合成「写入 → 触发」链（上传 HTML/脚本到内网可达的静态目录）。
4. 同站点其他服务端发起请求的功能也优先指到 `192.168.1.x` 段。

## 常见失败原因
1. 未登录 ⇒ 302 跳登录页，看不到内联 JS（先 `/mobile/member/index` 自证 200 且含本人手机号）。
2. 页面走 CDN/缓存 ⇒ 拿到旧版本，可加随机 query 或换 UA。
3. 相似模板的其他站点该值可能不同（写域名、写别的 IP 段），别直接套字面量，用 `grep -oE "uploadurl[^;]{0,80}"` 现取。
4. 把「192.168.1.2 不可达」当成「漏洞不成立」——成立的是信息泄露，不是可达性。

## 取证留档
`g_zfb_index.html`（登录态 GET /mobile/zfb/index，200/10082B，第 209 / 223 行命中）。