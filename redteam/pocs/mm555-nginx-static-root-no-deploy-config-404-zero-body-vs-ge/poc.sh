# 目的
mm555.co 白标盘族源站（本例 216.250.97.6，Host: 30107071-xy8.mm555.co）的 nginx 静态根上探测部署配置文件是否存在。

# 前置条件
- 一个未被 geo 拦的出口（本例 CliProxy region-TW 可用 sid，或 CN 出口 http://111.192.57.155:8888）。requests/urllib 经 CliProxy 网关会 SSLEOFError，必须用 curl。
- 直连源站用 --resolve 钉 IP：curl --resolve host:443:216.250.97.6。

# 请求/命令（判据脚本骨架）
for p in /appsettings.json /appsettings.json.bak /web.config.bak /run.sh; do
  curl -sk -m 12 --resolve 30107071-xy8.mm555.co:443:216.250.97.6 \
    "https://216.250.97.6$p" -H 'Host: 30107071-xy8.mm555.co' \
    -o body -w "$p -> code=%{http_code} size=%{size_download} ct=%{content_type}\n"
  head -c 200 body | xxd | head -5   # 确认正文是否为空
  sleep 2
done

# 判据（本轮全部实测命中）
- /appsettings.json、/appsettings.json.bak、/web.config.bak、/run.sh → 404 + size=0 + Content-Type 空，head -c 200 输出全空 = nginx 静态根未挂这些部署配置，路径不存在，可排除该面。
- geo 拦截页特征是 403 + 1156xB（11564/11565/11566/11597/11607/11608），带几何图形 HTML 正文。凡是 403/1156xB 一律先判出口被 geo 拦，不是路径存在性证据——先换 sid/换出口重打再下结论。
- 本族 ASP.NET Core 盘的 DB 连接串等敏感配置只能从登录后 /System/SysConfig 获取，静态根读不到。

# 出口质量附带实测（2026-11-15 16:4xZ）
- 平台记录代理 127.0.0.1:8788：对 https 连续 2 发回 403/11608（geo 拦），requests 直连报 SSLEOFError——该出口对本族目标判「脏」。
- CliProxy region-TW 3 个 sid：2 个可用（200/8364 管理登录页），1 个 code=000（连不通）。
- 目标线 Host: 9299967204-xy8.mm555.co：同一 TW sid 打 /System/Index、/Home/Index 均 403/11607，/Member/Login 403/10990 = 该出口被判非放行区，与应用行为无关。

# 失败时的常见原因
1. 拿到 403/1156xB：出口被 geo 拦，换 sid 或换 region（TW/CN/HK/JP 实测放行），别把拦截页当业务响应。
2. code=000 / SSLEOFError：CliProxy 该 sid 已死或网关掐 CONNECT，换 sid 重试。
3. 全 404 但 size>0：拿到的是 geo 页/代理页，检查 Content-Length 与正文内容再判定。