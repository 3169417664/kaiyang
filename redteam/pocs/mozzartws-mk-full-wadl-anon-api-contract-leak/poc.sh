# MozzartWS-MK 全量 WADL 匿名可读 —— 复现脚本
# 目标：api.mozzartbet.mk（源站 185.130.133.3）上下文 /MozzartWS，Jersey 2.43 / Tomcat 9.0.83
# 全程零 Cookie / 零 Authorization，只发 GET + OPTIONS，不投业务参数、不读 PII。

HOST=${HOST:-api.mozzartbet.mk}
ORIGIN=${ORIGIN:-185.130.133.3}
UA='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36'

echo "== 1) 取全量 WADL（经 CF） =="
curl -sk --noproxy '*' -A "$UA" -o wadl_cf.xml \
  -w '%{http_code} %{size_download} %{content_type}\n' \
  "https://$HOST/MozzartWS/application.wadl?detail=true"

echo "== 2) 取全量 WADL（直连源站，绕边缘） =="
curl -sk --noproxy '*' -A "$UA" --resolve "$HOST:443:$ORIGIN" -o wadl_origin.xml \
  -w '%{http_code} %{size_download} %{content_type}\n' \
  "https://$HOST/MozzartWS/application.wadl?detail=true"

echo "== 3) 离线解析契约 =="
grep -c '<method '  wadl_origin.xml
grep -c '<resource ' wadl_origin.xml
grep -o 'jersey:generatedBy="[^"]*"' wadl_origin.xml | head -1

echo "== 4) 负对照（排除兜底伪 200） =="
curl -sk --noproxy '*' -A "$UA" -o /dev/null \
  -w 'root %{http_code} %{size_download}\n' "https://$HOST/"
curl -sk --noproxy '*' -A "$UA" -o /dev/null \
  -w "rand %{http_code} %{size_download}\n" "https://$HOST/zzq9f3a2c-$RANDOM/x/y"

echo "== 5) 只读资源 OPTIONS 回读资源级 WADL（handler 匿名可达） =="
for p in info/bettingShops external.json/businessunits external.json/communication-states \
         external.json/health-check info/loadAverage external.json/maintenance/get-message; do
  curl -sk --noproxy '*' -A "$UA" -X OPTIONS -o /dev/null \
    -w "$p %{http_code} %{size_download}\n" "https://$HOST/MozzartWS/$p"
  sleep 3
done

# 判据汇总：
#  200 / application/vnd.sun.wadl+xml / 860,049B / jersey:generatedBy="Jersey: 2.43 2024-05-02 09:30:48"
#  1976 个 <method、518 条 <resource、485 条带方法的资源路径
#  负对照 404（Tomcat 9.0.83 错误页 751B/783B）
#  6/6 OPTIONS 200 + allow: HEAD,GET,OPTIONS
#  经 CF 与直连源站同为 200/860049，CF 不额外拦截