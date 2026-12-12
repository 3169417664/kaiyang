# 验证过的对照（同一 UA / 同一出口，www.oyunfor.com）
curl -s -o /dev/null -w '%{http_code} %{size_download}\n' https://www.oyunfor.com/          # 403 5544  + cf-mitigated: challenge
curl -s -o /dev/null -w '%{http_code} %{size_download}\n' https://www.oyunfor.com/%3F       # 200 197265 真实首页
curl -s -o /dev/null -w '%{http_code} %{size_download}\n' https://www.oyunfor.com/index.php%3F  # 404 41934 真实应用 404
curl -s -o /dev/null -w '%{http_code} %{size_download}\n' https://www.oyunfor.com/robots.txt    # 200 205

# Host 路由矩阵探针（SNI 固定为 www，只改 Host）
for h in www.oyunfor.com partner.oyunfor.com zzq_nonexist.oyunfor.com; do
  curl -s -o /tmp/b -D /tmp/h -w "$h %{http_code} %{size_download}\n" \
    -A "$ARTEX_UA" -H "Host: $h" https://www.oyunfor.com/zzq_nx%3F
  md5sum /tmp/b | cut -c1-16
done
# 判据：530/17B "error code: 1016" = CF 无此 vhost；522/521 = 记录存在但 CF 连不上源站；
#       403/553B(cloudflare 页脚, 无 cf-mitigated) = CF 直接拒该 Host；其它状态码/真实正文 = 到源站。

# 变体清单：/%3F、/<任意>%3F、/robots.txt、/favicon.ico、任意 .js/.css/.json 静态路径
# 注意：%253F、?%3F、**/%3F 等编码叠加形态未测；先试 %3F 单层。