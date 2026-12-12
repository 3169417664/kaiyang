#!/usr/bin/env bash
# Epay 易支付 2020.02 —— /admin/ /user/ 控制器文件存在性预言机
# 用法: bash epay_controller_oracle.sh https://pay.example.com
# 判据: 存在 -> HTTP 200 + <title>业务标题</title>（未登录常带 window.location.href='./login.php'）
#       不存在 -> HTTP 404 + body 精确等于 "Template file not found"（约 23 字节）
set -u
HOST="${1:?usage: $0 https://host}"
CURL="curl -sk --noproxy '*' --max-time 15"
# 平台走记录代理时去掉 --noproxy；走本地代理且污染响应时改为 -x ''

probe () {
  local p="$1"
  local out code size body
  out=$($CURL -o /tmp/epay_body.$$ -w '%{http_code} %{size_download}' "$HOST$p")
  code=${out%% *}; size=${out##* }
  body=$(head -c 400 /tmp/epay_body.$$ | tr -d '\r\n')
  if [ "$code" = "404" ] && printf '%s' "$body" | grep -q 'Template file not found'; then
    printf '%-32s %s %s  ABSENT\n' "$p" "$code" "$size"
  elif [ "$code" = "200" ]; then
    local title
    title=$(printf '%s' "$body" | sed -n 's/.*<title>\([^<]*\)<\/title>.*/\1/p')
    printf '%-32s %s %s  EXISTS  title=%s\n' "$p" "$code" "$size" "${title:-<none>}"
  else
    printf '%-32s %s %s  UNKNOWN(需人工看body)\n' "$p" "$code" "$size"
  fi
  rm -f /tmp/epay_body.$$
}

echo "== 0) 两态基线（必须先确认 oracle 成立） =="
probe /admin/order.php
probe "/admin/zzz-nonexist-$RANDOM.php"

echo
echo "== 1) admin 控制器字典 =="
for c in index login order record settle log ajax code download user sett ng config template backup export upload file pay channel; do
  probe "/admin/$c.php"
done

echo
echo "== 2) user(商户/用户中心) 控制器字典 =="
for c in index login reg ajax test order record settle download config template pay account api; do
  probe "/user/$c.php"
done

echo
echo "== 3) 目录直读（部分安装未禁 index listing） =="
for d in /admin/ /user/ /includes/ /config/ /template/; do
  $CURL -o /dev/null -w "$d -> %{http_code} %{size_download}\n" "$HOST$d"
done