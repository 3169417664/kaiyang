# im.wiiwju.cn —— 主文档缺失 HSTS/安全响应头 + 边缘 CDN 缓存键缺陷（复现脚本）
# 目标: im.wiiwju.cn   边缘: L1:1（66.203.151.121 / 66.203.148.85）
# 说明: 纯静态站，未发现可被缓存欺骗/投毒的敏感响应，定级 Low；若后续接入动态/鉴权接口需重估。

T=im.wiiwju.cn
CURL="curl --noproxy '*' -sS"

echo "== 0. 边缘 IP =="
getent hosts "$T"

echo "== 1. 主文档安全响应头（判据：无 HSTS / CSP / XFO / XCTO / Referrer-Policy / Permissions-Policy）=="
for p in / /djson.json /static/index.html; do
  echo "--- $p"
  $CURL -D - -o /dev/null "https://$T$p"
done

echo "== 2. 静态资源是否带 HSTS（证明配置存在但未覆盖主文档）=="
$CURL -D - -o /dev/null "https://$T/static/js/index.1791975934131.js"
# 期望: Cache-Control: max-age=43200
#       Strict-Transport-Security: max-age=31536000
#       X-Cache-Status: HIT from L1:1
#       Via: L1:1

echo "== 3. 下载入口同样无 HSTS =="
$CURL -D - -o /dev/null "https://$T/apk/ltb.apk"
# 期望: 200, Content-Type: application/vnd.android.package-archive,
#       Content-Length: 38298008, 无 HSTS, 无 Via/X-Cache-Status

echo "== 4. 明文首跳（301 不等于有 HSTS，可被 SSL-strip 改写）=="
$CURL -D - -o /dev/null "http://$T/"
# 期望: 301 Moved Permanently / Location: https://im.wiiwju.cn/ / Content-Length: 166

echo "== 5. 缓存键与缓存策略探针（按扩展名缓存、忽略 no-store/query/Cookie）=="
# 5.1 源站声明 no-store 仍被缓存
$CURL -D - -H 'Cache-Control: no-cache' -o z1.bin "https://$T/z2139ev.ico"      # 期望 MISS from L1:1
$CURL -D - -o z2.bin "https://$T/z2139ev.ico?b=2"                                # 期望 HIT from L1:1
md5sum z1.bin z2.bin   # 期望同一 md5（本次 57bb321e00604e6011d489f503e9eb4c）

# 5.2 query / Cookie 不进缓存键
$CURL -D - -o q1.bin "https://$T/z2139q.ico?a=111"                # MISS
$CURL -D - -o q2.bin "https://$T/z2139q.ico?b=222"                # HIT
$CURL -D - -H 'Cookie: sid=whatever' -o q3.bin "https://$T/z2139q.ico?b=222"  # HIT

# 5.3 扩展名大小写归一化
$CURL -D - -o c1.bin "https://$T/z2139c.ICO"   # 第一轮 MISS
$CURL -D - -o c2.bin "https://$T/z2139c.ico"   # 第二轮期望 HIT（同一缓存对象）

echo "== 判据汇总 =="
# 1) 主文档无 HSTS 而静态资源有 -> 等效全站无 HSTS，首跳 301 可被 MITM 改写
# 2) 缓存忽略 Cache-Control / query / Cookie，扩展名大小写归一化 -> CWE-524
# 3) 仅当同一边缘存在可被该规则缓存的动态/鉴权响应时，才升级为缓存欺骗/投毒
