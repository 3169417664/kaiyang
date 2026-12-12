#!/bin/bash
# dujiaoka 支付通道清单测绘（40 发内、纯 GET、串行 2s）
# 用途：分「路由未注册 / 控制器已注册 / 控制器异常」三档，并与前端选择器取差集
set -u
B="${1:?usage: $0 https://host [gid]}"
GID="${2:-47}"
UA="${ARTEX_UA:-Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36}"
SN=AAAAAAAAAAAAAAAA
OUT=pay_matrix_$(date +%s); mkdir -p "$OUT"; : > "$OUT/matrix.tsv"

probe(){
  local tag="$1" url="$2" f="$OUT/$tag.html"
  local out code bytes tt sha title mark="" 
  out=$(curl -sk --noproxy '*' --max-time 30 -A "$UA" -o "$f" -w '%{http_code}\t%{size_download}\t%{time_total}' "$url")
  code=$(echo "$out"|cut -f1); bytes=$(echo "$out"|cut -f2); tt=$(echo "$out"|cut -f3)
  sha=$(sha256sum "$f"|cut -c1-16)
  title=$(grep -oE '<title>[^<]*</title>' "$f"|head -1|sed 's/<[^>]*>//g')
  grep -q '<hr><center>nginx</center>' "$f" && mark="${mark}NGINX404;"
  grep -q '订单不存在' "$f" && mark="${mark}NO_ORDER;"
  grep -qi 'Server Error' "$f" && mark="${mark}LARAVEL500;"
  grep -qi 'Whoops\|SQLSTATE\|Stack trace' "$f" && mark="${mark}DEBUG_LEAK;"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$tag" "$code" "$bytes" "$tt" "$sha" "$title" "$mark" | tee -a "$OUT/matrix.tsv"
  sleep 2
}

# 0) 对照：未注册 handle 必须 404；detail-order-sn 必须 200（证明前缀可达 Laravel）
probe "CTRL_unknown_handle" "$B/index.php/pay/zzzzzzzz/aliweb/$SN"
probe "CTRL_detail_prefix"  "$B/index.php/detail-order-sn/$SN"

# 1) 3 段（改过路由的站通常全 404，仅作排除）
for h in alipay paypal payjs vpay stripe epay mugglepay aliweb; do
  probe "P3_$h" "$B/index.php/pay/$h/$SN"
done

# 2) 4 段（主力判据）
for h in alipay paypal payjs vpay stripe epay mugglepay aliweb; do
  for w in aliweb notify return; do
    probe "P4_${h}_${w}" "$B/index.php/pay/$h/$w/$SN"
  done
done

# 3) 前端挂载清单（关键：与 200 档取差集）
curl -sk --noproxy '*' --max-time 40 -A "$UA" -o "$OUT/buy.html" "$B/buy/$GID"
echo "=== 前端选择器 data-type ==="
grep -oE 'data-type="[a-z0-9_]+"[^>]*data-id="[0-9]+"' "$OUT/buy.html" | sort -u
echo "=== 各 handle 在 /buy 页面出现次数（0 = 前端未挂） ==="
for h in alipay paypal payjs vpay stripe epay mugglepay aliweb; do
  printf '%s=%s ' "$h" "$(grep -o "$h" "$OUT/buy.html" | wc -l)"
done; echo
echo "=== 三档统计 ==="
awk -F'\t' '{print $2"/"$3}' "$OUT/matrix.tsv" | sort | uniq -c
echo "产物: $OUT/"