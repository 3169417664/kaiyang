#!/usr/bin/env bash
# DrixPay 供应链后端（shop.dxpayapp.com）文档暴露 + 未鉴权业务数据 探测
# 用法: bash shop_dxpayapp_swagger_unauth.sh [BASE]
#   BASE 默认 https://shop.dxpayapp.com
# 特性: 全程只读（GET / 分页 POST），不改任何状态；有本地代理时强制 --noproxy '*'
set -u
BASE="${1:-https://shop.dxpayapp.com}"
CURL="curl -sS --noproxy '*' --max-time 20 -H User-Agent:Mozilla/5.0"

echo "===== 1. 接口文档入口 ====="
for p in /v3/api-docs /swagger-resources /doc.html /swagger-ui/index.html; do
  code=$($CURL -o /dev/null -w '%{http_code}' "$BASE$p")
  size=$($CURL -o /dev/null -w '%{size_download}' "$BASE$p")
  echo "$p -> $code (${size}B)"
done

echo
echo "===== 2. OpenAPI 文档落地并统计 ====="
$CURL "$BASE/v3/api-docs" -o shop_openapi.json
if command -v jq >/dev/null; then
  echo "info: $(jq -c '.info' shop_openapi.json)"
  echo "path 数量: $(jq '.paths|keys|length' shop_openapi.json)"
  echo "--- path 清单 ---"
  jq -r '.paths|keys[]' shop_openapi.json
else
  echo "已保存 shop_openapi.json（装 jq 可自动统计）"
  head -c 300 shop_openapi.json; echo
fi

echo
echo "===== 3. 未鉴权业务数据 ====="
echo "--- POST /product/list ---"
$CURL -H 'Content-Type: application/json' \
  -d '{"pageNum":1,"pageSize":3}' "$BASE/product/list" | head -c 800; echo
echo
echo "--- POST /product/details (body 为裸 id 文本) ---"
$CURL -H 'Content-Type: text/plain' \
  --data '906766819774169088' "$BASE/product/details" | head -c 800; echo
echo
echo "--- GET /payment/drixpay/rate/usdt ---"
$CURL "$BASE/payment/drixpay/rate/usdt" | head -c 400; echo

echo
echo "===== 4. 负控：这些应返回 401 token不能为空 ====="
for p in /user/get-user-data /payment/drixpay/balance /order/list-mine /express-rule/list-all; do
  echo -n "$p -> "
  $CURL -X POST -H 'Content-Type: application/json' -d '{}' "$BASE$p" | head -c 200; echo
done
